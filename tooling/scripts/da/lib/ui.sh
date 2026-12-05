#!/bin/bash

# Stores matched accounts for fallback interactive selection
account_match_candidates="[]"

# Update account_match_candidates only when it is currently empty and we have
# a meaningful list of candidates to present to the caller.
update_account_candidates_if_empty() {
    local candidates="$1"

    if [[ -z "$candidates" || "$candidates" == "[]" || "$candidates" == "null" ]]; then
        return 0
    fi

    if [[ -z "$account_match_candidates" || "$account_match_candidates" == "[]" ]]; then
        account_match_candidates="$candidates"
    fi
}

find_account_by_exact_name() {
    local accounts="$1"
    local search_lower="$2"
    local match=""

    match=$(printf '%s' "$accounts" | jq -c --arg name "$search_lower" '
        (.accountList // .)
        | map(
            (.accountName // "") as $raw
            | ($raw | ascii_downcase) as $lower
            | select($lower == $name)
        )
        | .[0]
    ' 2>/dev/null)

    if [[ "$match" == "null" ]]; then
        match=""
    fi

    printf '%s' "$match"
}

find_account_by_id() {
    local accounts="$1"
    local account_id="$2"
    local match=""

    match=$(printf '%s' "$accounts" | jq -c --arg id "$account_id" '
        (.accountList // .)
        | map(select(.accountId == $id))
        | .[0]
    ' 2>/dev/null)

    if [[ "$match" == "null" ]]; then
        match=""
    fi

    printf '%s' "$match"
}

match_accounts_by_segment() {
    local accounts="$1"
    local needle="$2"
    local segment="$3"

    if [[ -z "$needle" ]]; then
        echo "[]"
        return 0
    fi

    local result="[]"

    if [[ "$segment" == "prefix" ]]; then
        result=$(printf '%s' "$accounts" | jq -c --arg needle "$needle" '
            (.accountList // .)
            | map(
                (.accountName // "") as $raw
                | ($raw | ascii_downcase | split("-")[0]) as $token
                | if $token | contains($needle) then . else empty end
            )
        ' 2>/dev/null)
    else
        result=$(printf '%s' "$accounts" | jq -c --arg needle "$needle" '
            (.accountList // .)
            | map(
                (.accountName // "") as $raw
                | ($raw | ascii_downcase | split("-") | last) as $token
                | if $token | contains($needle) then . else empty end
            )
        ' 2>/dev/null)
    fi

    if [[ -z "$result" ]]; then
        result="[]"
    fi

    printf '%s' "$result"
}

resolve_segment_matches() {
    local accounts="$1"
    local search_term="$2"

    local prefix_lower=""
    local suffix_lower=""

    if [[ "$search_term" == *"-"* ]]; then
        local prefix_part="${search_term%%-*}"
        local suffix_part="${search_term##*-}"

        if [[ -n "$prefix_part" ]]; then
            prefix_lower="$(to_lowercase "$prefix_part")"
        fi

        if [[ -n "$suffix_part" ]]; then
            suffix_lower="$(to_lowercase "$suffix_part")"
        fi
    fi

    if [[ -z "$prefix_lower" && -z "$suffix_lower" ]]; then
        echo ""
        return 1
    fi

    local prefix_matches="[]"
    local suffix_matches="[]"
    local combined_matches="[]"
    local prefix_count="0"
    local suffix_count="0"
    local combined_count="0"

    if [[ -n "$prefix_lower" ]]; then
        prefix_matches=$(match_accounts_by_segment "$accounts" "$prefix_lower" "prefix")
        prefix_count=$(json_array_length "$prefix_matches")
    fi

    if [[ -n "$suffix_lower" ]]; then
        suffix_matches=$(match_accounts_by_segment "$accounts" "$suffix_lower" "suffix")
        suffix_count=$(json_array_length "$suffix_matches")
    fi

    if [[ -n "$prefix_lower" && -n "$suffix_lower" ]]; then
        combined_matches=$(printf '%s' "$accounts" | jq -c --arg prefix "$prefix_lower" --arg suffix "$suffix_lower" '
            (.accountList // .)
            | map(
                (.accountName // "") as $raw
                | ($raw | ascii_downcase) as $lower
                | ($lower | split("-")[0]) as $pref
                | ($lower | split("-") | last) as $suf
                | if ($pref | contains($prefix)) and ($suf | contains($suffix)) then . else empty end
            )
        ' 2>/dev/null)

        if [[ -z "$combined_matches" ]]; then
            combined_matches="[]"
        fi

        combined_count=$(json_array_length "$combined_matches")

        if [[ "$combined_count" == "1" ]]; then
            first_json_array_element "$combined_matches"
            return 0
        elif (( combined_count > 1 )); then
            update_account_candidates_if_empty "$combined_matches"
        else
            local union="[]"
            union=$(printf '%s\n%s\n' "$prefix_matches" "$suffix_matches" | jq -s -c 'add | unique_by(.accountId)' 2>/dev/null)
            if [[ -z "$union" ]]; then
                union="[]"
            fi
            update_account_candidates_if_empty "$union"
        fi
    fi

    if [[ "$prefix_count" == "1" && "$suffix_count" == "0" ]]; then
        first_json_array_element "$prefix_matches"
        return 0
    elif (( prefix_count > 1 && suffix_count == 0 )); then
        update_account_candidates_if_empty "$prefix_matches"
    fi

    if [[ "$suffix_count" == "1" && "$prefix_count" == "0" ]]; then
        first_json_array_element "$suffix_matches"
        return 0
    elif (( suffix_count > 1 && prefix_count == 0 )); then
        update_account_candidates_if_empty "$suffix_matches"
    fi

    echo ""
    return 1
}

resolve_partial_matches() {
    local accounts="$1"
    local search_lower="$2"
    local partial_matches="[]"

    partial_matches=$(printf '%s' "$accounts" | jq -c --arg name "$search_lower" '
        (.accountList // .)
        | map(
            (.accountName // "") as $raw
            | ($raw | ascii_downcase) as $lower
            | if $lower | contains($name) then . else empty end
        )
    ' 2>/dev/null)

    if [[ -z "$partial_matches" ]]; then
        partial_matches="[]"
    fi

    local partial_count
    partial_count=$(json_array_length "$partial_matches")

    if [[ "$partial_count" == "1" ]]; then
        first_json_array_element "$partial_matches"
        return 0
    elif (( partial_count > 1 )); then
        update_account_candidates_if_empty "$partial_matches"
    fi

    echo ""
    return 1
}

# Display a menu of AWS accounts and let user select one
# Arguments: accounts (JSON string containing account list)
# Returns: JSON object of selected account
show_account_menu() {
    local accounts="$1"
    local account_list=""
    local selection=""
    
    # Extract and format accounts
    local extracted_accounts=""
    if ! extracted_accounts=$(printf '%s' "$accounts" | jq -r '.accountList' 2>&1); then
        echo "❌ Error: Failed to extract accountList: $extracted_accounts" >&2
        return 1
    fi

    if ! account_list=$(printf '%s' "$extracted_accounts" | jq -r '.[] | "\(.accountId) - \(.accountName)"' 2>&1); then
        echo "❌ Error: Failed to format accounts list: $account_list" >&2
        return 1
    fi
    
    # Display menu with manual numbering (to stderr so it's not captured)
    echo "" >&2
    echo "Available accounts:" >&2
    local counter=1
    while IFS= read -r line; do
        echo " $counter) $line" >&2
        ((counter++))
    done <<< "$account_list"
    echo "" >&2
    
    # Get user selection (prompt to stderr, but read from stdin)
    echo -n "Enter account number or name: " >&2
    read selection
    
    # Handle selection by number or name
    if [[ "$selection" =~ ^[0-9]+$ ]]; then
        # Selection by number - use extracted_accounts for indexing
        select_account_by_number "$selection" "$extracted_accounts"
    else
        # Selection by name or ID
        select_account_by_name "$selection" "$accounts"
    fi
}

# Select account by menu number
# Arguments: number (string), accounts (JSON array, not the full response)
# Returns: JSON object of selected account
select_account_by_number() {
    local number="$1"
    local accounts="$2"
    local account_info=""
    
    # Now accounts is the direct array, not nested
    if ! account_info=$(printf '%s' "$accounts" | jq -c ".[$((number-1))]" 2>/dev/null); then
        echo "❌ Invalid selection number: $number" >&2
        return 1
    fi
    
    if [[ "$account_info" == "null" ]]; then
        echo "❌ Invalid selection number: $number" >&2
        return 1
    fi
    
    echo "$account_info"
}

# Select account by name or account ID
# Arguments: name_or_id (string), accounts (JSON string)
# Returns: JSON object of selected account or empty string if not found
select_account_by_name() {
    local name_or_id="$1"
    local accounts="$2"
    local account_info=""
    local search_lower=""

    account_match_candidates="[]"
    search_lower="$(to_lowercase "$name_or_id")"

    account_info=$(find_account_by_exact_name "$accounts" "$search_lower")
    if [[ -n "$account_info" ]]; then
        echo "$account_info"
        return 0
    fi

    account_info=$(find_account_by_id "$accounts" "$name_or_id")
    if [[ -n "$account_info" ]]; then
        echo "$account_info"
        return 0
    fi

    account_info=$(resolve_segment_matches "$accounts" "$name_or_id")
    if [[ -n "$account_info" ]]; then
        echo "$account_info"
        return 0
    fi

    account_info=$(resolve_partial_matches "$accounts" "$search_lower")
    if [[ -n "$account_info" ]]; then
        echo "$account_info"
        return 0
    fi

    echo ""
}

# Try to resolve a role via a fuzzy hint. On a single match the role name is
# printed and the function returns 0. On multiple matches a trimmed role list
# (JSON) is printed and the function returns 2. When no match is found it
# returns 1 with no output.
match_role_hint() {
    local roles="$1"
    local role_hint="$2"

    if [[ -z "$roles" || -z "$role_hint" ]]; then
        return 1
    fi

    local hint_lower=""
    hint_lower="$(to_lowercase "$role_hint")"

    if [[ -z "$hint_lower" ]]; then
        return 1
    fi

    local match_json=""
    match_json=$(printf '%s' "$roles" | jq -c --arg hint "$hint_lower" '
        def normalize($name):
          if ($name | startswith("AWSReservedSSO_")) then
            ($name | sub("^AWSReservedSSO_";"") | sub("_.*$";""))
          else
            $name
          end;
        def lower($s): ($s // "" | ascii_downcase);

        (.roleList // .) as $list
        | {
            exact: [$list[] | select((lower(.roleName) == $hint) or (lower(normalize(.roleName)) == $hint)) | {roleName: .roleName}],
            prefix: [$list[] | select((lower(.roleName) | startswith($hint)) or (lower(normalize(.roleName)) | startswith($hint))) | {roleName: .roleName}],
            contains: [$list[] | select((lower(.roleName) | contains($hint)) or (lower(normalize(.roleName)) | contains($hint))) | {roleName: .roleName}]
          }
    ' 2>/dev/null)

    if [[ -z "$match_json" || "$match_json" == "null" ]]; then
        return 1
    fi

    local tier
    for tier in exact prefix contains; do
        local candidates=""
        local count="0"
        candidates=$(printf '%s' "$match_json" | jq -c ".${tier}" 2>/dev/null)
        if [[ -z "$candidates" || "$candidates" == "null" ]]; then
            continue
        fi

        count=$(printf '%s' "$candidates" | jq 'length' 2>/dev/null)
        if [[ -z "$count" || "$count" == "0" ]]; then
            continue
        fi

        if [[ "$count" == "1" ]]; then
            printf '%s' "$candidates" | jq -r '.[0].roleName'
            return 0
        else
            printf '%s' "$candidates" | jq -c '{roleList: .}'
            return 2
        fi
    done

    return 1
}

# Display a menu of roles and let user select one
# Arguments: account_info (JSON object), role_hint (optional string)
# Returns: Selected role name string
select_role() {
    local account_info="$1"
    local role_hint="$2"
    local account_id=""
    local roles=""
    local role_count=""
    
    # Extract account ID
    if ! account_id=$(echo "$account_info" | jq -r '.accountId' 2>/dev/null); then
        echo "❌ Error: Failed to extract account ID" >&2
        return 1
    fi
    
    # Get roles for the account
    roles=$(get_account_roles "$account_id")
    
    # Count available roles - handle both formats
    if ! role_count=$(echo "$roles" | jq -r '(.roleList // .) | length' 2>/dev/null); then
        echo "❌ Error: Failed to parse roles" >&2
        return 1
    fi

    if [[ -n "$role_hint" ]]; then
        local role_match_output=""
        local match_status=1

        role_match_output=$(match_role_hint "$roles" "$role_hint")
        match_status=$?

        if [[ $match_status -eq 0 ]]; then
            echo "$role_match_output"
            return 0
        elif [[ $match_status -eq 2 ]]; then
            echo "🔀 Multiple roles matched '$role_hint'. Please choose:" >&2
            local chosen_role=""
            if ! chosen_role=$(show_role_menu "$role_match_output"); then
                return 1
            fi
            echo "$chosen_role"
            return 0
        elif [[ "$role_count" != "1" ]]; then
            echo "ℹ️  No roles matched '$role_hint'. Showing full role list." >&2
        fi
    fi
    
    if [[ "$role_count" == "0" ]]; then
        echo "❌ No roles available for this account" >&2
        return 1
    elif [[ "$role_count" == "1" ]]; then
        # Only one role available, select it automatically
        echo "$roles" | jq -r '(.roleList // .)[0].roleName'
    else
        # Multiple roles, show menu
        show_role_menu "$roles"
    fi
}

# Display a menu of roles for selection
# Arguments: roles (JSON array of role objects)
# Returns: Selected role name string
show_role_menu() {
    local roles="$1"
    local role_list=""
    local selection=""
    
    # Parse roles into a readable list - handle both formats
    if ! role_list=$(echo "$roles" | jq -r '(.roleList // .) | .[] | .roleName' 2>/dev/null); then
        echo "❌ Error: Failed to parse roles list" >&2
        return 1
    fi
    
    # Display menu (to stderr so it's not captured)
    echo "" >&2
    echo "Available roles:" >&2
    local counter=1
    while IFS= read -r line; do
        echo " $counter) $line" >&2
        ((counter++))
    done <<< "$role_list"
    echo "" >&2
    
    # Get user selection (prompt to stderr)
    echo -n "Select role number: " >&2
    read selection
    echo "" >&2
    
    # Validate and return selection
    if [[ "$selection" =~ ^[0-9]+$ ]]; then
        local role_name=""
        if ! role_name=$(echo "$roles" | jq -r "(.roleList // .)[$((selection-1))].roleName" 2>/dev/null); then
            echo "❌ Invalid role selection: $selection" >&2
            return 1
        fi
        
        if [[ "$role_name" == "null" ]]; then
            echo "❌ Invalid role selection: $selection" >&2
            return 1
        fi
        
        echo "$role_name"
    else
        echo "❌ Please enter a valid number" >&2
        return 1
    fi
}

# Display success message with profile information
# Arguments: profile_name (string)
# Returns: Prints success message with usage instructions
show_success_message() {
    local profile_name="$1"
    
    if [[ "${DEBUG}" == "true" ]]; then
        echo "" 
        echo "🎉 Success! AWS profile configured:"
        echo "   Profile: $profile_name"
        echo ""
    fi

}
