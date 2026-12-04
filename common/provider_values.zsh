# Network-free helpers shared by provider adapters in this repository.

provider_json_is_object(){
emulate -LR zsh
print -rn -- "$1"|jq -se 'length == 1 and (.[0] | type == "object")' >/dev/null 2>&1
}

provider_integer_in_range(){
emulate -LR zsh
(( $# == 3 ))||return 1
[[ "$1" == <-> && "$2" == <-> && "$3" == <-> ]]||return 1
(( $1 >= $2 && $1 <= $3 ))
}

provider_merge_boolean_signals(){
emulate -LR zsh
typeset signal
typeset saw_unknown=0
(( $# ))||return 0
for signal in "$@";do
case "$signal" in
true)print -rn -- "true"
return 0
;;
false) ;;
*)saw_unknown=1
esac
done
(( saw_unknown ))||print -rn -- "false"
}

provider_has_observation(){
emulate -LR zsh
typeset observation
for observation in "$@";do
case "${observation:l}" in
""|"null"|"unknown") ;;
*)return 0
esac
done
return 1
}

provider_http_failure_status(){
emulate -LR zsh
typeset http_code="$1"
typeset response_body="$2"
if [[ "$http_code" == "403" && "$response_body" == *"Sorry, you have been blocked"* && "$response_body" == *"Cloudflare"* ]];then
print -rn -- "cloudflare_blocked"
elif [[ "$http_code" == "429" ]];then
print -rn -- "rate_limited"
elif [[ "$http_code" == [0-9][0-9][0-9] && "$http_code" != "000" ]];then
print -rn -- "http_$http_code"
else
print -rn -- "network_error"
fi
}

# Decode curl's bounded body + newline + HTTP-code envelope. Callers still own
# endpoints, credentials, acceptable success codes, and response schemas. A
# non-2xx reply keeps its bounded body in [error_body] for callers that classify
# a documented error (Shodan's 404, ipapi's 403); [body] stays success-only.
provider_decode_http_response(){
emulate -LR zsh
typeset wire_response="$1" curl_exit="$2" http_code response_body
typeset -gA provider_http_response
provider_http_response=([status]=network_error [body]="" [http_code]="" [error_body]="")
case "$curl_exit" in
0) ;;
28)provider_http_response[status]=timeout; return 1 ;;
35)provider_http_response[status]=tls_error; return 1 ;;
60)provider_http_response[status]=tls_verification_failed; return 1 ;;
*)return 1 ;;
esac
[[ "$wire_response" == *$'\n'* ]]||return 1
http_code="${wire_response##*$'\n'}"
response_body="${wire_response%$'\n'*}"
[[ "$http_code" == [0-9][0-9][0-9] ]]||return 1
provider_http_response[http_code]="$http_code"
if (( 10#$http_code < 200 || 10#$http_code > 299 ));then
provider_http_response[status]=$(provider_http_failure_status "$http_code" "$response_body")
provider_http_response[error_body]="$response_body"
return 1
fi
provider_http_response[status]=ok
provider_http_response[body]="$response_body"
return 0
}

# Read several fields in one jq pass. PROGRAM is a comma-separated list of jq
# expressions, each yielding one scalar for JSON; NAME... label them in order.
# Fills provider_fields with jq -r spellings (null -> "null", NULs dropped).
# Returns 1, with provider_fields empty, on a jq error or a value-count mismatch.
typeset -gA provider_fields=()
provider_json_fields(){
emulate -LR zsh
typeset json="$1" program="$2" joined
shift 2
typeset -a values
typeset -i index
provider_fields=()
joined=$(print -rn -- "$json"|jq -j "[$program] | map(if . == null then \"null\" else (tostring | explode | map(select(. != 0)) | implode) end) | join(\"\\u0000\") + \"\\u0000\"" 2>/dev/null)||return 1
values=("${(@0)${joined%$'\0'}}")
(( ${#values} == $# ))||return 1
for (( index = 1; index <= $#; index++ ));do
provider_fields[${@[index]}]="${values[index]}"
done
}

# Decimal shapes for provider coordinates, radii and ratios (no arithmetic).
is_nonnegative_decimal(){
local decimal_pattern='^[0-9]+([.][0-9]+)?$'
[[ "$1" =~ $decimal_pattern ]]
}

is_signed_decimal(){
local decimal_pattern='^-?[0-9]+([.][0-9]+)?$'
[[ "$1" =~ $decimal_pattern ]]
}
