#!/bin/bash

# Generic shell helpers shared across modules
trim_whitespace() {
    local value="$1"
    value="${value#"${value%%[![:space:]]*}"}"
    value="${value%"${value##*[![:space:]]}"}"
    printf '%s' "$value"
}

# Lowercase helper to keep transformations readable at call sites.
to_lowercase() {
    local value="$1"
    printf '%s' "$value" | tr '[:upper:]' '[:lower:]'
}

# Convenience wrapper for jq length that degrades gracefully on parse errors.
json_array_length() {
    local json_payload="$1"

    if [[ -z "$json_payload" ]]; then
        echo "0"
        return 0
    fi

    local length
    length=$(printf '%s' "$json_payload" | jq 'length' 2>/dev/null)

    if [[ -z "$length" || "$length" == "null" ]]; then
        echo "0"
    else
        echo "$length"
    fi
}

# Safely return the first element of a JSON array, ignoring null/empty payloads.
first_json_array_element() {
    local json_payload="$1"

    if [[ -z "$json_payload" || "$json_payload" == "[]" ]]; then
        echo ""
        return 1
    fi

    local element
    element=$(printf '%s' "$json_payload" | jq -c '.[0]' 2>/dev/null)

    if [[ -z "$element" || "$element" == "null" ]]; then
        echo ""
        return 1
    fi

    printf '%s' "$element"
    return 0
}

# Handle AWS_PROFILE export when sourced; acts as a no-op when the script is executed
# because environment changes would be discarded.
# Arguments: profile_name (string), skip_k8s (boolean)
# Returns: Sets AWS_PROFILE (when sourced) and displays appropriate messages
handle_script_execution() {
    local profile_name="$1"
    local skip_k8s_flag="$2"

    if [[ -z "$profile_name" ]]; then
        echo "❌ Error: Profile name is required" >&2
        return 1
    fi

    if [[ "${script_executed:-false}" == true ]]; then
        # Environment variables set here won't survive once the script exits; the
        # export command has already been printed when export_mode=true.
        return 0
    fi

    export AWS_PROFILE="$profile_name"

    if [[ "${DEBUG}" == "true" ]]; then
        echo "✅ AWS_PROFILE exported to current shell: $profile_name" >&2

        if [[ "$skip_k8s_flag" != true ]]; then
            show_k8s_status
        fi
    fi
}

# Capture stdout of the provided command/function into the named variable and
# fail fast if the command returns a non-zero exit status.
capture_output_or_fail() {
    local __target_var="$1"
    shift

    local __output
    if ! __output="$("$@")"; then
        return 1
    fi

    printf -v "$__target_var" '%s' "${__output}"
    return 0
}

# Print high-level usage information, mirroring the docs but keeping it handy in
# the CLI. Always emitted to stdout so callers can capture it if desired.
show_help() {
    cat <<'EOF'
Usage:
  source ./da.sh [account-hint] [flags]
  ./da.sh [account-hint] [flags]

Flags:
  --skip-k8s, -skip-k8s          Skip Kubernetes kubeconfig updates
  -p, --portal <value>           Override SSO region (use `cn` for China partition)
  -n, --namespace <value>        Switch kubectl namespace after context setup
  -r, --role <value>             Prefer SSO role (fuzzy match with menu fallback)
  -s, --step-function[=NAME]     Trigger temporary-privileges Step Function (requires account hint)
  -h, --help                     Show this message

Examples:
  source ./da.sh                             # interactive account selection
  source ./da.sh account-env                 # non-interactive, fuzzy match
  source ./da.sh account-env -s              # run Step Function for that account
  ./da.sh account-env                        # print export command for reuse
  eval "$(./da.sh account-env)"                # persist AWS_PROFILE after execution

EOF
}

# Validate required dependencies
# Arguments: None
# Returns: 0 if all dependencies are available, exits with error if missing
check_dependencies() {
    local missing_deps=()
    
    # Check for required commands
    local required_commands=("aws" "jq")
    for cmd in "${required_commands[@]}"; do
        if ! command -v "$cmd" >/dev/null 2>&1; then
            missing_deps+=("$cmd")
        fi
    done
    
    # Check for optional Kubernetes tools
    if ! command -v "kubectl" >/dev/null 2>&1; then
        echo "⚠️  kubectl not found - Kubernetes features will be disabled" >&2
    fi
    
    # Report missing dependencies
    if [[ ${#missing_deps[@]} -gt 0 ]]; then
        echo "❌ Missing required dependencies:" >&2
        for dep in "${missing_deps[@]}"; do
            echo "   - $dep" >&2
        done
        echo "" >&2
        echo "Please install the missing dependencies and try again." >&2
        return 1
    fi
}
