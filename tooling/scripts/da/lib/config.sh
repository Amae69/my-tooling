#!/bin/bash

# Configuration helpers: load defaults from .env, allow overrides via flags or
# environment, and provide a clean validation layer before any AWS calls.

# Track optional defaults supplied by configuration files.
default_role_hint=""
default_namespace_hint=""
default_role_applied=false
default_namespace_applied=false
SSOStartURLCN=""

# Load configuration from environment variables or config file.
# Sets global variables: SSOStartURL, SSORegion, honouring overrides.
# Returns: 0 on success, non-zero otherwise.
load_config() {
    # Try to load from .env file in script directory first
    # We need to find the directory where da.sh is located
    local script_dir=""

    if [[ -n "${DA_ROOT_DIR:-}" && -f "${DA_ROOT_DIR}/da.sh" ]]; then
        script_dir="$(cd "${DA_ROOT_DIR}" && pwd)"
    else
        # When config.sh is sourced from da.sh, we need to go back to da.sh's directory
        # Check if we can find da.sh in the parent directory
        local parent_dir="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")/.." && pwd)"
        if [[ -f "$parent_dir/da.sh" ]]; then
            script_dir="$parent_dir"
        else
            # Fallback: use current working directory if it contains da.sh
            if [[ -f "./da.sh" ]]; then
                script_dir="$(pwd)"
            else
                # Last resort: assume we're in the right directory
                script_dir="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
            fi
        fi
    fi

    local env_file="$script_dir/.env"

    if [[ -f "$env_file" ]]; then
        echo "✅ Loading configuration from $env_file"
        set -a  # automatically export all variables
        source "$env_file"
        set +a  # turn off auto-export
    else
        echo "⚠️  .env file not found at: $env_file" >&2
    fi

    # Try to load from environment variables
    SSOStartURL="${SSO_START_URL:-}"
    SSOStartURLCN="${SSO_START_URL_CN:-}"
    SSORegion="${SSO_REGION:-}"
    
    # If not set in environment, try to load from config file
    local config_file="${HOME}/.da/config"
    if [[ -f "$config_file" ]]; then
        source "$config_file"
    fi
    
    # Capture optional defaults for role/namespace.
    default_role_hint="${DEFAULT_ROLE:-}"
    default_namespace_hint="${DEFAULT_NAMESPACE:-}"
    default_role_applied=false
    default_namespace_applied=false

    # Once hints captured, clear their exported counterparts to avoid leaking
    # into subsequent shell sessions after the script terminates.
    unset DEFAULT_ROLE DEFAULT_NAMESPACE

    # Apply overrides (region first to preserve legacy behaviour)
    apply_region_override
    apply_role_override
    apply_namespace_override
    
    echo "Config loaded: SSOStartURL='$SSOStartURL', SSORegion='$SSORegion'"
}

# Apply optional region override based on CLI flags or environment
# Arguments: None
# Returns: Updates SSORegion/SSOStartURL in-place when override is present
apply_region_override() {
    local override=""

    if [[ -n "$region_override" ]]; then
        override="$region_override"
    elif [[ -n "$requested_region" ]]; then
        override="$requested_region"
    fi

    if [[ -z "$override" ]]; then
        return
    fi

    case "$override" in
        cn)
            SSORegion="cn-north-1"
            if [[ -n "$SSOStartURLCN" ]]; then
                SSOStartURL="$SSOStartURLCN"
                echo "🌐 Region override applied: cn → $SSORegion (using SSO_START_URL_CN)" >&2
            elif [[ "$SSOStartURL" =~ awsapps\.cn($|/) ]]; then
                echo "🌐 Region override applied: cn → $SSORegion (using existing SSO_START_URL)" >&2
            else
                echo "⚠️  Region override applied: cn → $SSORegion. Set SSO_START_URL_CN in .env for China partitions." >&2
            fi
            ;;
        *)
            SSORegion="$override"
            echo "🌐 Region override applied: using $SSORegion" >&2
            ;;
    esac
}

# Apply optional role override sourced from configuration. Configuration
# defaults take precedence over CLI-provided hints when present.
apply_role_override() {
    local override_source=""
    local override_value=""

    if [[ -n "$default_role_hint" ]]; then
        override_value="$(trim_whitespace "$default_role_hint")"
        override_source="config"
    elif [[ -n "$requested_role" ]]; then
        override_value="$(trim_whitespace "$requested_role")"
        override_source="cli"
    else
        return
    fi

    if [[ -z "$override_value" ]]; then
        return
    fi

    requested_role="$override_value"

    if [[ "$override_source" == "config" ]]; then
        default_role_applied=true
        echo "🎯 Default role applied from configuration: $requested_role" >&2
    else
        default_role_applied=false
    fi
}

# Apply optional namespace override sourced from configuration. Configuration
# defaults take precedence over CLI-provided hints when present.
apply_namespace_override() {
    local override_source=""
    local raw_value=""

    if [[ -n "$default_namespace_hint" ]]; then
        raw_value="$default_namespace_hint"
        override_source="config"
    elif [[ -n "$namespace_override" ]]; then
        raw_value="$namespace_override"
        override_source="cli"
    elif [[ -n "$requested_namespace" ]]; then
        raw_value="$requested_namespace"
        override_source="cli"
    else
        return
    fi

    local normalized=""
    normalized="$(to_lowercase "$(trim_whitespace "$raw_value")")"

    if [[ -z "$normalized" ]]; then
        return
    fi

    requested_namespace="$normalized"
    namespace_override="$normalized"

    if [[ "$override_source" == "config" ]]; then
        default_namespace_applied=true
        echo "🎯 Default namespace applied from configuration: $requested_namespace" >&2
    else
        default_namespace_applied=false
    fi
}

# Prompt user whether to apply configured defaults for role/namespace.
confirm_default_preferences() {
    local have_defaults=false

    if [[ "$default_role_applied" == true && -n "$requested_role" ]]; then
        have_defaults=true
    fi

    if [[ "$default_namespace_applied" == true && -n "$requested_namespace" ]]; then
        have_defaults=true
    fi

    if [[ "$have_defaults" == false ]]; then
        return
    fi

    echo "" >&2
    echo "Defaults detected from configuration:" >&2
    if [[ "$default_role_applied" == true ]]; then
        echo "  • Role: $requested_role" >&2
    fi
    if [[ "$default_namespace_applied" == true ]]; then
        echo "  • Namespace: $requested_namespace" >&2
    fi

    echo -n "Apply these defaults? [Y/n]: " >&2
    local response=""
    read -r response

    if [[ "$response" =~ ^[Nn] ]]; then
        if [[ "$default_role_applied" == true ]]; then
            requested_role=""
            default_role_applied=false
            echo "ℹ️  Default role will be ignored for this run." >&2
        fi

        if [[ "$default_namespace_applied" == true ]]; then
            requested_namespace=""
            namespace_override=""
            default_namespace_applied=false
            echo "ℹ️  Default namespace will be ignored for this run." >&2
        fi
    else
        echo "✅ Configuration defaults retained." >&2
    fi

    echo "" >&2
}
