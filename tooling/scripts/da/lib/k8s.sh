#!/bin/bash

# Get all EKS clusters in the current AWS account/region
# Arguments: profile_name (string), region (string)
# Returns: Array of cluster names
get_eks_clusters() {
    local profile_name="$1"
    local region="$2"
    
    if [[ -z "$profile_name" ]]; then
        echo "❌ Error: Profile name is required" >&2
        return 1
    fi
    
    if [[ -z "$region" ]]; then
        region="eu-central-1"
    fi
    
    local clusters=""
    if ! clusters=$(aws eks list-clusters --profile "$profile_name" --region "$region" --output text --query 'clusters' 2>/dev/null); then
        echo ""
        return 0
    fi
    
    echo "$clusters"
}

# Update kubeconfig for a specific EKS cluster
# Arguments: cluster_name (string), profile_name (string), region (string)
# Returns: 0 on success, 1 on error
update_kubeconfig_for_cluster() {
    local cluster_name="$1"
    local profile_name="$2"
    local region="$3"
    
    if [[ -z "$cluster_name" || -z "$profile_name" ]]; then
        echo "❌ Error: Cluster name and profile name are required" >&2
        return 1
    fi
    
    if [[ -z "$region" ]]; then
        region="eu-central-1"
    fi
    
    if [[ "${DEBUG}" == "true" ]]; then
        echo "🔧 Updating kubeconfig for cluster: $cluster_name" >&2
    fi
    
    local update_output=""
    if update_output=$(AWS_PROFILE="$profile_name" AWS_DEFAULT_REGION="$region" \
        aws eks update-kubeconfig \
            --name "$cluster_name" \
            --region "$region" \
            --profile "$profile_name" \
            2>&1); then
        # Suppress stdout unless DEBUG is set; the command is verbose by default.
        if [[ "${DEBUG}" == "true" && -n "$update_output" ]]; then
            echo "$update_output" >&2
        fi
        echo "✅ Kubeconfig updated for cluster: $cluster_name" >&2
        return 0
    else
        echo "⚠️  Failed to update kubeconfig for cluster: $cluster_name" >&2
        if [[ -n "$update_output" ]]; then
            echo "$update_output" >&2
        fi
        return 1
    fi
}

# Update kubeconfig for all EKS clusters in the account
# Arguments: profile_name (string), region (string)
# Returns: Number of successfully configured clusters
update_all_kubeconfigs() {
    local profile_name="$1"
    local region="$2"
    local success_count=0
    
    if [[ -z "$region" ]]; then
        region="eu-central-1"
    fi
    
    if [[ "${DEBUG}" == "true" ]]; then
        echo "🔍 Looking for EKS clusters in region: $region" >&2
    fi

    # Get list of EKS clusters
    local clusters=""
    clusters=$(get_eks_clusters "$profile_name" "$region")
    
    if [[ -z "$clusters" ]]; then
        echo "ℹ️  No EKS clusters found in this account/region" >&2
        return 0
    fi
    
    # Convert space-separated string to array
    local cluster_array=($clusters)
    local total_clusters=${#cluster_array[@]}
    
    echo "📋 Found $total_clusters EKS cluster(s): ${cluster_array[*]}" >&2
    
    # Update kubeconfig for each cluster
    for cluster in "${cluster_array[@]}"; do
        if update_kubeconfig_for_cluster "$cluster" "$profile_name" "$region"; then
            ((success_count++))
        fi
    done
    
    if [[ "${DEBUG}" == "true" ]]; then
        if [[ $success_count -eq $total_clusters ]]; then
            echo "🎉 Successfully configured kubeconfig for all $success_count cluster(s)" >&2
        elif [[ $success_count -gt 0 ]]; then
            echo "⚠️  Configured $success_count out of $total_clusters clusters" >&2
        else
            echo "❌ Failed to configure any clusters" >&2
        fi
    fi

    echo "$success_count"
}

# Get the current kubectl context
# Arguments: None
# Returns: Current context name or empty if not set
get_current_kubectl_context() {
    kubectl config current-context 2>/dev/null || echo ""
}

# Automatically configure Kubernetes for the AWS profile
# Arguments: profile_name (string), account_info (JSON), namespace_hint (string)
# Returns: 0 on success, 1 if no clusters found
auto_configure_kubernetes() {
    local profile_name="$1"
    local account_info="$2"
    local namespace_hint="$3"
    local region=""
    
    # Determine region based on account name (US accounts use us-east-1)
    local account_name=""
    account_name=$(echo "$account_info" | jq -r '.accountName // empty' 2>/dev/null)
    
    if [[ -n "$account_name" ]]; then
        local account_lower="$(printf '%s' "$account_name" | tr '[:upper:]' '[:lower:]')"
        # Check if account name contains "us" as a separate word/segment
        if [[ "$account_lower" =~ (^|[^a-z])us([^a-z]|$) || "$account_lower" == "sotus" ]]; then
            region="us-east-1"
        fi
    fi
    
    # Fall back to profile region if not determined by account name
    if [[ -z "$region" ]]; then
        region="$(read_profile_property "$profile_name" "region")"
    fi
    
    if [[ -z "$region" ]]; then
        region="eu-central-1"
    fi
    
    echo "" >&2
    echo "🚢 Configuring Kubernetes access..." >&2
    if [[ -n "$account_name" ]]; then
        echo "   Account: $account_name" >&2
    fi
    echo "   Region: $region" >&2
    
    # Update kubeconfig for all clusters
    local configured_count
    configured_count=$(update_all_kubeconfigs "$profile_name" "$region")
    
    if [[ $configured_count -gt 0 ]]; then
        # Show current context
        local current_context
        current_context=$(get_current_kubectl_context)
        if [[ -n "$current_context" ]]; then
            echo "📍 Current kubectl context: $current_context" >&2
        fi

        if [[ -n "$namespace_hint" ]]; then
            switch_kubectl_namespace "$namespace_hint"
        fi
        
        return 0
    else
        if [[ -n "$namespace_hint" ]]; then
            echo "ℹ️  Skipping namespace switch because no Kubernetes contexts were configured." >&2
        fi
        return 1
    fi
}

# Switch the active namespace for the current kubectl context, falling back to
# the default namespace when the requested one is unavailable.
# Arguments: namespace (string)
# Returns: 0 on success, 1 on failure/fallback
switch_kubectl_namespace() {
    local namespace="$1"

    if [[ -z "$namespace" ]]; then
        return 0
    fi

    local current_context=""
    current_context=$(get_current_kubectl_context)

    if [[ -z "$current_context" ]]; then
        echo "⚠️  No active kubectl context; skipping namespace switch for '$namespace'." >&2
        return 1
    fi

    if ! kubectl get namespace "$namespace" --request-timeout=5s >/dev/null 2>&1; then
        echo "⚠️  Namespace '$namespace' unavailable or inaccessible. Falling back to 'default'." >&2
        if kubectl config set-context --current --namespace=default >/dev/null 2>&1; then
            echo "ℹ️  kubectl namespace reset to: default" >&2
        else
            echo "⚠️  Failed to reset kubectl namespace to default." >&2
        fi
        return 1
    fi

    if kubectl config set-context --current --namespace="$namespace" >/dev/null 2>&1; then
        echo "✅ kubectl namespace set to: $namespace" >&2
        return 0
    else
        echo "⚠️  Failed to switch kubectl namespace to '$namespace'. Falling back to 'default'." >&2
        if kubectl config set-context --current --namespace=default >/dev/null 2>&1; then
            echo "ℹ️  kubectl namespace reset to: default" >&2
        else
            echo "⚠️  Failed to reset kubectl namespace to default." >&2
        fi
        return 1
    fi
}

# Show Kubernetes configuration status
# Arguments: None
# Returns: Prints current kubectl configuration
show_k8s_status() {
    echo "" >&2
    echo "🚢 Kubernetes Configuration:" >&2
    
    local current_context
    current_context=$(get_current_kubectl_context)
    
    if [[ -n "$current_context" ]]; then
        echo "   Current context: $current_context" >&2
        
        # Try to get cluster info
        if kubectl cluster-info --request-timeout=5s >/dev/null 2>&1; then
            echo "   Status: ✅ Connected" >&2
        else
            echo "   Status: ⚠️  Not connected or unreachable" >&2
        fi
    else
        echo "   Status: ❌ No context set" >&2
    fi
    
    echo "" >&2
}
