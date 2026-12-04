# Derived from xykt/IPQuality. See UPSTREAM.md and LICENSE before modifying or
# redistributing this file.
# IP2Location's public lookup embeds a target-specific JSON example. Read that
# data without executing page scripts or deriving false flags from missing text.
# Parsers use provider_json_fields and the page fallback provider_http_get;
# standalone fixture runs load them here.
(( ${+functions[provider_json_fields]} ))||source "${${(%):-%x}:A:h:h}/common/provider_values.zsh"
(( ${+functions[provider_http_get]} ))||source "${${(%):-%x}:A:h:h}/common/http_request.zsh"
ip2location_page_response(){
emulate -LR zsh
typeset page="$1" target="$2"
(( ${#page} <= 262144 ))||return 1
print -rn -- "$page"|jq -Rrse --arg target "$target" '
  def one: if length == 1 then .[0] else null end;
  ([match("<h1\\b[^>]*>IP Address (?<ip>[0-9a-fA-F:.]+)</h1>"; "g") | .captures[0].string] | one) as $heading |
  ([match("<pre\\b[^>]*\\bid=\"code2\"[^>]*>\\s*<code\\b[^>]*>(?<json>[^<]*)</code>\\s*</pre>"; "gs") | .captures[0].string] | one) as $example |
  select($heading == $target and $example != null) |
  ($example | gsub("&quot;"; "\"") | gsub("&#39;"; "\u0027") |
    gsub("&lt;"; "<") | gsub("&gt;"; ">") | gsub("&amp;"; "&") | fromjson) |
  select(type == "object" and .ip == $target)
' 2>/dev/null
}

ip2location_response_is_valid(){
emulate -LR zsh
print -rn -- "$1"|jq -L "${${(%):-%x}:A:h:h}/common" -e --arg target "$2" '
  include "json_values";
  type == "object" and .ip == $target and .error == null and
  (.as_info == null or (.as_info | type == "object")) and
  (.proxy == null or (.proxy | type == "object")) and
  (.country_code == null or (.country_code | type == "string" and test("^[A-Z]{2}$"))) and
  text_or_null(.usage_type; 128) and text_or_null(.as_info.as_usage_type; 128) and
  integer_or_null(.fraud_score; 0; 99) and
  ([.is_proxy, .proxy.is_public_proxy, .proxy.is_web_proxy, .proxy.is_tor,
    .proxy.is_vpn, .proxy.is_data_center, .proxy.is_spammer, .proxy.is_web_crawler,
    .proxy.is_scanner, .proxy.is_botnet] | all(boolean_or_null(.))) and
  ([.fraud_score, .is_proxy, .proxy.is_vpn, .proxy.is_tor, .proxy.is_data_center] | any(. != null))
' >/dev/null 2>&1
}

# IP2Location usage codes ("DCH", "ISP/MOB", ...): the first code's stype label.
ip2location_usage_label(){
case "${1%%/*}" in
"COM")print -rn -- "${stype[business]}" ;;
"DCH")print -rn -- "${stype[hosting]}" ;;
"EDU")print -rn -- "${stype[education]}" ;;
"GOV")print -rn -- "${stype[government]}" ;;
"ORG")print -rn -- "${stype[organization]}" ;;
"MIL")print -rn -- "${stype[military]}" ;;
"LIB")print -rn -- "${stype[library]}" ;;
"CDN")print -rn -- "${stype[cdn]}" ;;
"ISP")print -rn -- "${stype[lineisp]}" ;;
"MOB")print -rn -- "${stype[mobile]}" ;;
"SES")print -rn -- "${stype[spider]}" ;;
"RSV")print -rn -- "${stype[reserved]}" ;;
""|"null")print -rn -- "${stype[unknown]}" ;;
*)print -rn -- "${stype[other]}"
esac
}

db_ip2location(){
show_progress "${sinfo[database]}IP2LOCATION"
ip2location=()
ip2location[source]=check_place_relay
check_place_fetch_json "$1" "$IP" "db=ip2location"||true
ip2location[status]="$PROVIDER_RESPONSE_STATUS"
local RESPONSE="$PROVIDER_RESPONSE_BODY"
if [[ "${ip2location[status]}" == ok ]] && ! ip2location_response_is_valid "$RESPONSE" "$IP";then
ip2location[status]=invalid_response
fi
if [[ "${ip2location[status]}" != ok ]];then
ip2location[relay_status]="${ip2location[status]}"
ip2location[source]=public_demo
provider_http_get "$1" "https://www.ip2location.com/$IP" 262144
ip2location[status]="${provider_http_response[status]}"
[[ "${ip2location[status]}" == ok ]]||return 0
if ! RESPONSE=$(ip2location_page_response "${provider_http_response[body]}" "$IP") ||
   ! ip2location_response_is_valid "$RESPONSE" "$IP";then
ip2location[status]=invalid_response
return 0
fi
fi
provider_json_fields "$RESPONSE" '
  .usage_type,
  .as_info.as_usage_type' usetype comtype||true
ip2location+=("${(@kv)provider_fields[@]}")
ip2location[susetype]=$(ip2location_usage_label "${ip2location[usetype]}")
ip2location[scomtype]=$(ip2location_usage_label "${ip2location[comtype]}")
provider_json_fields "$RESPONSE" '
  .country_code,
  .is_proxy,
  .proxy.is_public_proxy,
  .proxy.is_web_proxy' countrycode proxy0 proxy1 proxy2||true
ip2location+=("${(@kv)provider_fields[@]}")
ip2location[proxy]=$(provider_merge_boolean_signals "${ip2location[proxy0]}" "${ip2location[proxy1]}" "${ip2location[proxy2]}")
provider_json_fields "$RESPONSE" '
  .proxy.is_tor,
  .proxy.is_vpn,
  .proxy.is_data_center,
  .proxy.is_spammer' tor vpn server abuser||true
ip2location+=("${(@kv)provider_fields[@]}")
provider_json_fields "$RESPONSE" '
  .proxy.is_web_crawler,
  .proxy.is_scanner,
  .proxy.is_botnet' robot1 robot2 robot3||true
ip2location+=("${(@kv)provider_fields[@]}")
ip2location[robot]=$(provider_merge_boolean_signals "${ip2location[robot1]}" "${ip2location[robot2]}" "${ip2location[robot3]}")
ip2location[score]=$(print -rn -- "$RESPONSE"|jq -r '.fraud_score')
if ! provider_integer_in_range "${ip2location[score]}" 0 99;then
ip2location[score]=""
fi
ip2location[risk]=""
}
