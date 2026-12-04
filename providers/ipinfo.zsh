# IPinfo public widget: basic network/location context for the report header.
# Derived from xykt/IPQuality. See UPSTREAM.md and LICENSE before modifying or
# redistributing this file.
# Parsers use provider_json_fields; standalone fixture runs load it here.
(( ${+functions[provider_json_fields]} ))||source "${${(%):-%x}:A:h:h}/common/provider_values.zsh"

db_ipinfo(){
show_progress "${sinfo[database]}IPinfo"
ipinfo=()
typeset RESPONSE
# The widget looks up the target over either transport family. As upstream did,
# an IPv6 target is looked up without the -i interface binding (local CurlARG
# shadows it for provider_http_get only).
[[ $IP == *:* ]]&&local CurlARG=""
provider_http_get "" "https://ipinfo.io/widget/demo/$IP" 262144 -L
ipinfo[status]="${provider_http_response[status]}"
[[ "${ipinfo[status]}" == ok ]]||return 0
RESPONSE="${provider_http_response[body]}"
if ! print -rn -- "$RESPONSE"|jq -e 'type == "object" and (.data | type == "object") and ([.data.asn, .data.company, .data.privacy, .data.abuse] | all(. == null or type == "object"))' >/dev/null 2>&1;then
ipinfo[status]=invalid_response
return 0
fi
local field
provider_json_fields "$RESPONSE" '.data.asn.type, .data.company.type, .data.country,
  .data.privacy.proxy, .data.privacy.tor, .data.privacy.vpn, .data.privacy.hosting,
  (.data.asn.asn | if type == "string" then ltrimstr("AS") else . end), .data.asn.name,
  .data.city, .data.postal, .data.timezone, .data.loc, .data.abuse.country' \
  usetype comtype countrycode proxy tor vpn server asn org city post timezone loc regcountrycode||{
ipinfo[status]=invalid_response
return 0
}
for field in usetype comtype countrycode proxy tor vpn server asn org city post timezone regcountrycode;do
ipinfo[$field]="${provider_fields[$field]}"
done
ipinfo[susetype]=$(styled_provider_type "${ipinfo[usetype]}")
ipinfo[scomtype]=$(styled_provider_type "${ipinfo[comtype]}")
local ISO3166=$(<"$REF_DIR/iso3166.json") location="${provider_fields[loc]}"
# "lat,lon"; without a comma both halves keep the raw value and fail the decimal checks.
ipinfo[lat]="${location%%,*}"
ipinfo[lon]="${${location#*,}%%,*}"
ipinfo[country]=$(print -rn -- "$ISO3166"|jq --arg code "${ipinfo[countrycode]}" -r '.[] | select(.["alpha-2"] == $code) | .name')
ipinfo[continent]=$(print -rn -- "$ISO3166"|jq --arg code "${ipinfo[countrycode]}" -r '.[] | select(.["alpha-2"] == $code) | .region')
ipinfo[regcountry]=$(print -rn -- "$ISO3166"|jq --arg code "${ipinfo[regcountrycode]}" -r '.[] | select(.["alpha-2"] == $code) | .name')
if is_signed_decimal "${ipinfo[lat]}"&&is_signed_decimal "${ipinfo[lon]}";then
ipinfo[dms]=$(generate_dms "${ipinfo[lat]}" "${ipinfo[lon]}")
ipinfo[map]=$(location_map_url "${ipinfo[lat]}" "${ipinfo[lon]}" "1001")
else
ipinfo[dms]="null"
ipinfo[map]="null"
fi
}
