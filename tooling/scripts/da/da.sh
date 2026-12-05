#!/bin/bash

# Entry point for the DA tooling. Keeps orchestration small and pushes
# the heavy logic into ./lib modules so the flow below reads top-to-bottom,
# regardless of whether the script is sourced or executed.

script_executed=false
if [[ "${BASH_SOURCE[0]:-}" == "${0:-}" ]]; then
    script_executed=true
fi

# Source modules
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
source "$SCRIPT_DIR/lib/config.sh"
source "$SCRIPT_DIR/lib/util.sh"
source "$SCRIPT_DIR/lib/aws.sh"
source "$SCRIPT_DIR/lib/sso.sh"
source "$SCRIPT_DIR/lib/ui.sh"
source "$SCRIPT_DIR/lib/args.sh"
source "$SCRIPT_DIR/lib/k8s.sh"

# Resolve account, role, and AWS profile before finalising the session.
run_profile_flow() {
    echo "🔍 Fetching available roles from AWS SSO..."

    capture_output_or_fail account_payload get_sso_accounts || return 1

    local account_info=""
    capture_output_or_fail account_info get_account_info || return 1

    local role_name=""
    capture_output_or_fail role_name select_role "$account_info" "$requested_role" || return 1

    local profile_name=""
    capture_output_or_fail profile_name process_profile "$account_info" "$role_name" || return 1

    test_aws_profile "$profile_name"
    output_result "$profile_name"

    if [[ "$skip_k8s" != true ]]; then
        auto_configure_kubernetes "$profile_name" "$account_info" "$requested_namespace"
    fi

    handle_script_execution "$profile_name" "$skip_k8s"

    if [[ "$trigger_step_function" == true ]]; then
        trigger_step_function_execution "$profile_name" "$account_info" "$account_hint" "$step_function_name"
    fi

    return 0
}

ensure_prerequisites() {
    check_dependencies || return 1
    load_config
    confirm_default_preferences

    if ! ensure_sso_login; then
        echo "❌ SSO login failed. Exiting." >&2
        return 1
    fi

    return 0
}

# High-level driver: parse args, ensure dependencies, and run the orchestration.
# Arguments: full CLI invocation ($@)
main() {
    if ! parse_arguments "$@"; then
        return 1
    fi

    if [[ "$script_executed" == true ]]; then
        export_mode=true
    fi

    if [[ "$show_help_requested" == true ]]; then
        show_help
        return 0
    fi

    ensure_prerequisites || return 1

    run_profile_flow
}

if [[ "$script_executed" == true ]]; then
    main "$@"
    exit $?
else
    main "$@"
    return $?
fi
