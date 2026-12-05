#!/bin/bash

# AWS SSO utility layer. Handles token cache inspection, automatic re-login,
# and safe wrappers around the AWS CLI commands the rest of the tool depends on.

sso_temp_profile="temp-setup"
sso_access_token=""

# Strip any leading non-JSON chatter (e.g., login prompts) from AWS CLI output.
# Many SSO operations print helpful text before returning JSON; this helper keeps
# only the JSON portion so downstream jq parsing stays robust.
extract_json_payload() {
    local raw_output="$1"
    printf '%s\n' "$raw_output" | sed -n '/^[[:space:]]*[{[]/,$p'
}

# Locate the freshest cached SSO token on disk. The AWS CLI writes JSON blobs
# under ~/.aws/sso/cache; we use them to avoid redundant interactive logins.
# Arguments: none
# Returns: prints file path or nothing.
latest_sso_cache_file() {
    local sso_cache_dir="$HOME/.aws/sso/cache"
    if [[ ! -d "$sso_cache_dir" ]]; then
        return
    fi

    find "$sso_cache_dir" -name "*.json" -type f -exec ls -t {} + 2>/dev/null | head -n1
}

# Reset cached token so the next command will re-read from disk. Useful when we
# detect expired tokens and want to force a refresh.
reset_sso_access_token() {
    sso_access_token=""
}

# Light-weight validity check: if a cache file exists and has not expired, we
# treat the session as active and avoid an unnecessary login.
is_sso_active() {
    local cache_file=""
    cache_file=$(latest_sso_cache_file)

    if [[ -z "$cache_file" ]]; then
        return 1
    fi

    local expires_epoch=""
    expires_epoch=$(jq -r '(.expiresAt // .expiration // empty) | select(. != "") | fromdateiso8601?' "$cache_file" 2>/dev/null)

    if [[ -n "$expires_epoch" && "$expires_epoch" != "null" ]]; then
        local now_epoch="$(date +%s)"
        if (( expires_epoch > now_epoch )); then
            return 0
        fi
    fi

    # Fallback: accept cache files modified within last day
    local cache_dir="$(dirname "$cache_file")"
    if [[ -n "$(find "$cache_dir" -name "$(basename "$cache_file")" -mtime -1 2>/dev/null)" ]]; then
        return 0
    fi

    return 1
}

# Configure a temporary AWS profile for SSO operations
# Arguments: None
# Returns: 0 on success, exits on error
# Why is the temp profile setup necessary?
# The temporary profile (temp-setup) is needed because of how AWS SSO works:
# Chicken-and-egg problem: To list SSO accounts and roles, you need to authenticate with AWS SSO first
# SSO authentication requires a profile: AWS CLI's aws sso login command needs a profile with SSO configuration (start URL and region)
# We don't know the target profile yet: At the beginning, we don't know which account/role the user will select, so we can't use the final profile for authentication
# The temp profile acts as a "bootstrap" profile that:
# Contains just the SSO start URL and region (no account/role yet)
# Allows aws sso login to work
# Enables us to get the access token for listing accounts/roles
# Gets discarded after we create the real profile
configure_temp_sso_profile() {
    local temp_profile="$sso_temp_profile"
    local existing_start_url=""
    local existing_region=""

    existing_start_url="$(read_profile_property "$temp_profile" "sso_start_url")"
    existing_region="$(read_profile_property "$temp_profile" "sso_region")"

    if [[ "$existing_start_url" == "$SSOStartURL" && "$existing_region" == "$SSORegion" ]]; then
        if [[ "${DEBUG}" == "true" ]]; then
            echo "✅ Temp profile already configured correctly" >&2
        fi
        return 0
    fi

    echo "🔧 Configuring $temp_profile profile..."

    local block
    block=$(cat <<EOF
sso_start_url = $SSOStartURL
sso_region = $SSORegion
EOF
)

    write_profile_block "$(aws_config_file_path)" "$temp_profile" "$block"
}

# Perform AWS SSO login if not already authenticated
# Arguments: None
# Returns: 0 on success, exits on error
perform_sso_login() {
    local temp_profile="$sso_temp_profile"

    echo "🔑 SSO session expired. Logging in..."

    reset_sso_access_token

    # Perform SSO login
    if ! aws sso login --profile "$temp_profile"; then
        echo "❌ SSO login failed" >&2
        return 1
    fi

    echo "✅ SSO login successful"
}

# Get access token from SSO cache
# Arguments: None
# Returns: Access token string
get_sso_access_token() {
    local access_token=""
    local cache_file=""
    cache_file=$(latest_sso_cache_file)

    if [[ -n "$cache_file" && -f "$cache_file" ]]; then
        access_token=$(jq -r '.accessToken // empty' "$cache_file" 2>/dev/null)
    fi
    
    echo "$access_token"
}

# Ensure a usable SSO access token is cached; refreshes login if needed
# Arguments: None
# Returns: Prints access token on success
ensure_sso_access_token() {
    if [[ -n "$sso_access_token" ]]; then
        return 0
    fi

    local token=""
    token=$(get_sso_access_token)

    if [[ -z "$token" ]]; then
        perform_sso_login || return 1
        token=$(get_sso_access_token)
    fi

    if [[ -z "$token" ]]; then
        echo "❌ Unable to obtain AWS SSO access token" >&2
        return 1
    fi

    sso_access_token="$token"
}

# Execute an AWS SSO CLI command with automatic token management.
# Transparently refreshes tokens when the CLI reports an expired/invalid session.
# Arguments: operation (string) followed by additional aws CLI args.
# Returns: JSON output from AWS CLI or an error message.
execute_sso_command() {
    local operation="$1"
    shift

    ensure_sso_access_token || return 1

    local output=""
    output=$(AWS_PAGER="" aws sso "$operation" --output json --access-token "$sso_access_token" --region "$SSORegion" --profile "$sso_temp_profile" "$@" 2>&1)
    local cmd_status=$?

    if [[ $cmd_status -ne 0 ]] && echo "$output" | grep -q "UnauthorizedException\|InvalidToken\|expired"; then
        reset_sso_access_token
        perform_sso_login || return 1
        ensure_sso_access_token || return 1
        output=$(AWS_PAGER="" aws sso "$operation" --output json --access-token "$sso_access_token" --region "$SSORegion" --profile "$sso_temp_profile" "$@" 2>&1)
        cmd_status=$?
    fi

    echo "$output"
    return $cmd_status
}

# Ensure AWS SSO login is active, login if necessary
# Arguments: None
# Returns: 0 on success, exits on error
ensure_sso_login() {
    echo "🔐 Ensuring SSO login is active..."
    
    # Configure temp profile for SSO operations
    configure_temp_sso_profile
    
    # Check if already logged in, if not perform login
    if ! is_sso_active; then
        if ! perform_sso_login; then
            echo "❌ Aborting due to failed SSO login" >&2
            return 1
        fi
    fi

    # Double-check that a valid session now exists
    if ! is_sso_active; then
        echo "❌ Unable to validate AWS SSO session after login" >&2
        return 1
    fi

    return 0
}

# Fetch the list of AWS accounts reachable via the caller's SSO session.
# Arguments: none
# Returns: JSON string (the raw AWS CLI payload).
get_sso_accounts() {
    local accounts_raw=""
    local accounts=""

    accounts_raw=$(execute_sso_command "list-accounts")
    local cmd_status=$?

    if [[ $cmd_status -ne 0 ]]; then
        echo "❌ Failed to fetch SSO accounts. Error output:" >&2
        echo "$accounts_raw" >&2
        return 1
    fi

    accounts=$(extract_json_payload "$accounts_raw")

    if ! echo "$accounts" | jq empty 2>/dev/null; then
        echo "❌ Invalid JSON response from AWS SSO:" >&2
        echo "$accounts_raw" >&2
        return 1
    fi

    echo "$accounts"
}

# List roles for a given AWS account. Relies on the same execute_sso_command
# wrapper so token reuse and retries behave consistently for roles too.
# Arguments: account_id (string)
# Returns: JSON string of roles.
get_account_roles() {
    local account_id="$1"
    local roles_raw=""
    local roles=""
    
    if [[ -z "$account_id" ]]; then
        echo "❌ Account ID is required" >&2
        return 1
    fi
    
    roles_raw=$(execute_sso_command "list-account-roles" --account-id "$account_id")
    local aws_status=$?

    if [[ $aws_status -ne 0 ]]; then
        echo "❌ Failed to fetch roles for account $account_id" >&2
        echo "$roles_raw" >&2
        echo "❌ Please verify your SSO account access or configuration." >&2
        return 1
    fi

    roles=$(extract_json_payload "$roles_raw")

    # Validate JSON output
    if ! echo "$roles" | jq empty 2>/dev/null; then
        echo "❌ Invalid JSON response from AWS SSO for account roles" >&2
        echo "$roles_raw" >&2
        return 1
    fi
    
    echo "$roles"
}

# Quick health-check used by higher layers to decide whether a login prompt is
# required before continuing.
# Arguments: none
# Returns: 0 if the cached session works, non-zero otherwise.
validate_sso_session() {
    if execute_sso_command "list-accounts" >/dev/null 2>&1; then
        return 0
    fi

    return 1
}
