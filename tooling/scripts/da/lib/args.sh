#!/bin/bash

# Argument parsing and account lookup helpers. The exported globals from this
# file feed the rest of the flow (region overrides, positional account hints,
# skipping kube setup, etc.).

# Parse command line arguments and separate flags from positional arguments.
# Keeps support for both GNU-style `--flag=value` and space-separated values so
# sourcing from either bash or zsh behaves the same.
# Arguments: all command line arguments ($@)
# Returns: populates export_mode, skip_k8s, filtered_args, requested_region, requested_role, requested_namespace.
requested_region=""
requested_role=""
requested_namespace=""
account_hint=""
trigger_step_function=false
step_function_name=""
show_help_requested=false
account_match_candidates="[]"
account_payload=""
region_override=""
namespace_override=""

parse_arguments() {
    export_mode=false
    skip_k8s=false
    filtered_args=()
    requested_region=""
    requested_role=""
    requested_namespace=""
    trigger_step_function=false
    step_function_name=""
    show_help_requested=false
    account_match_candidates="[]"
    account_payload=""
    region_override=""
    namespace_override=""

    local expect_region_value="false"
    local expect_role_value="false"
    local expect_namespace_value="false"

    for arg in "$@"; do
        if [[ "$expect_region_value" == "true" ]]; then
            requested_region="$arg"
            expect_region_value="false"
            continue
        fi

        if [[ "$expect_role_value" == "true" ]]; then
            requested_role="$arg"
            expect_role_value="false"
            continue
        fi

        if [[ "$expect_namespace_value" == "true" ]]; then
            requested_namespace="$arg"
            expect_namespace_value="false"
            continue
        fi

        case "$arg" in
            --skip-k8s|-skip-k8s)
                skip_k8s=true
                ;;
            -p|--portal)
                expect_region_value="true"
                ;;
            -p=*|--portal=*)
                requested_region="${arg#*=}"
                ;;
            -r|--role)
                expect_role_value="true"
                ;;
            -r=*|--role=*)
                requested_role="${arg#*=}"
                ;;
            -n|--namespace)
                expect_namespace_value="true"
                ;;
            -n=*|--namespace=*)
                requested_namespace="${arg#*=}"
                ;;
            -h|--help)
                show_help_requested=true
                ;;
            -s|--step-function)
                trigger_step_function=true
                ;;
            -s=*|--step-function=*)
                trigger_step_function=true
                step_function_name="${arg#*=}"
                ;;
            *)
                filtered_args+=("$arg")
                ;;
        esac
    done

    if [[ "$expect_region_value" == "true" ]]; then
        echo "❌ Region value required for -p/--portal flag" >&2
        return 1
    fi

    if [[ "$expect_role_value" == "true" ]]; then
        echo "❌ Role value required for -r/--role flag" >&2
        return 1
    fi

    if [[ "$expect_namespace_value" == "true" ]]; then
        echo "❌ Namespace value required for -n/--namespace flag" >&2
        return 1
    fi

    if [[ -n "$requested_region" ]]; then
        requested_region="$(to_lowercase "$requested_region")"
    fi

    if [[ -n "$requested_role" ]]; then
        requested_role="$(trim_whitespace "$requested_role")"
    fi

    if [[ -n "$requested_namespace" ]]; then
        requested_namespace="$(to_lowercase "$(trim_whitespace "$requested_namespace")")"
    fi

    if [[ "$trigger_step_function" == true && ${#filtered_args[@]} -eq 0 ]]; then
        echo "❌ Step Function trigger (-s) requires an account hint" >&2
        return 1
    fi

    region_override="$requested_region"
    namespace_override="$requested_namespace"
}


# Resolve an account either based on the provided CLI argument or by dropping
# into the interactive picker. The helper also primes fuzzy-match candidates so
# fallback menus can be restricted to relevant entries.
# Arguments: accounts (JSON string of available accounts)
# Returns: JSON object containing the resolved account.
get_account_info() {
    local accounts_input="${1:-$account_payload}"

    if [[ -z "$accounts_input" ]]; then
        echo "❌ No account data available" >&2
        return 1
    fi

    local accounts="$accounts_input"
    local account_info=""
    
    if [[ ${#filtered_args[@]} -gt 0 ]]; then
        # zsh arrays are 1-indexed; fall back to index 1 when 0 is empty
        local account_arg="${filtered_args[0]}"
        if [[ -z "$account_arg" && ${#filtered_args[@]} -ge 1 ]]; then
            account_arg="${filtered_args[1]}"
        fi

        account_match_candidates="[]"
        account_hint="$account_arg"
        # DEBUG: Show available account names
        if [[ "${DEBUG}" == "true" ]]; then
            echo "Available accounts:" >&2
            echo "$accounts" | jq -r '.accountList[] | "\(.accountName)"' >&2
            echo "Trying to match: '$account_arg'" >&2
        fi
        if ! account_info=$(select_account_by_name "$account_arg" "$accounts"); then
            return 1
        fi

        if [[ -z "$account_info" ]]; then
            if ! account_info=$(handle_account_not_found "$account_arg" "$accounts"); then
                return 1
            fi
        fi
    else
        if ! account_info=$(show_account_menu "$accounts"); then
            return 1
        fi
    fi
    
    echo "$account_info"
}

# If no unique account can be determined from CLI input, gracefully drop into a
# constrained interactive flow (showing only candidate matches when possible).
# Arguments: account_name (string), accounts (JSON string)
# Returns: JSON object selected interactively.
handle_account_not_found() {
    local account_name="$1"
    local accounts="$2"
    
    echo "❌ Account '$account_name' not found in your SSO access." >&2

    local candidates_json="$account_match_candidates"
    local candidate_count=0
    if [[ -n "$candidates_json" && "$candidates_json" != "[]" ]]; then
        if ! candidate_count=$(echo "$candidates_json" | jq 'length' 2>/dev/null); then
            candidate_count=0
            candidates_json="[]"
        fi
    fi

    if (( candidate_count > 0 )); then
        echo "🔄 Matching accounts found. Please select from the list." >&2
        local filtered_accounts=""
        if ! filtered_accounts=$(printf '%s' "$candidates_json" | jq -c '{accountList: .}' 2>/dev/null); then
            echo "❌ Unable to prepare account selection list" >&2
            return 1
        fi

        local selection=""
        if ! capture_output_or_fail selection show_account_menu "$filtered_accounts"; then
            return 1
        fi
        account_match_candidates="[]"
        echo "$selection"
        return 0
    fi

    echo "🔄 Switching to interactive selection..." >&2
    account_match_candidates="[]"
    show_account_menu "$accounts"
}

# Process profile creation or reuse existing profile, with automatic IAM role assumption
# Arguments: account_info (JSON), role_name (string)
# Returns: profile_name (string)
process_profile() {
    local account_info="$1"
    local role_name="$2"
    local profile_name=""
    local existing_profile=""
    local account_id=""
    
    # Extract account ID with error checking
    if ! account_id=$(echo "$account_info" | jq -r '.accountId' 2>/dev/null); then
        if [[ "${DEBUG}" == "true" ]]; then
            echo "DEBUG account_info payload:" >&2
            printf '%s\n' "$account_info" >&2
        fi
        echo "❌ Error: Invalid account information format" >&2
        return 1
    fi
    
    # First, handle the SSO profile
    profile_name=$(generate_profile_name "$account_info" "$role_name")
    existing_profile=$(find_existing_profile "$account_id" "$role_name" "$profile_name")

    local sso_profile=""
    if [[ "$existing_profile" == "$profile_name" ]]; then
        if [[ "${DEBUG}" == "true" ]]; then
            echo "✅ SSO profile already exists: $existing_profile" >&2
        fi
        sso_profile="$existing_profile"
    else
        echo "🔧 Creating new SSO profile: $profile_name" >&2
        if ! configure_aws_profile "$profile_name" "$account_info" "$role_name"; then
            return 1
        fi
        sso_profile="$profile_name"
    fi
    
    # Test SSO profile
    test_aws_profile "$sso_profile"
    
    echo "$sso_profile"
}

# Output the final result based on export mode
# Arguments: profile_name (string)
# Returns: Prints export command or success message, sets AWS_PROFILE if not in export mode
output_result() {
    local profile_name="$1"
    
    if [[ "$export_mode" == true ]]; then
        echo "export AWS_PROFILE=$profile_name"
    else
        show_success_message "$profile_name"
        export AWS_PROFILE="$profile_name"
        echo "✅ AWS_PROFILE set to: $AWS_PROFILE"
    fi
}
