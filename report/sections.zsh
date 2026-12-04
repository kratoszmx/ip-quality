# Report header, basic-information, mail/DNSBL and footer sections.
# Derived from xykt/IPQuality. See UPSTREAM.md and LICENSE before modifying or
# redistributing this file.

show_head(){
print -r -- "${(l:72::#:)}"
calc_padding "$(printf '%*s' "${shead[ltitle]}" '')$IP" 72
print -r -- "$PADDING$Font_B${shead[title]}$Font_Cyan$IP$Font_Suffix"
calc_padding "${shead[git]}" 72
print -r -- "$PADDING$Font_U${shead[git]}$Font_Suffix"
print -r -- "${shead[ptime]}${shead[time]}  ${shead[ver]}"
print -r -- "${(l:72::#:)}"
}
show_basic(){
print -r -- "${sbasic[title]}"
typeset continent=""
[[ -n ${maxmind[continentcode]} && ${maxmind[continentcode]} != "null" ]]&&continent="[${maxmind[continentcode]}]${maxmind[continent]}"
report_basic_lines maxmind "$continent"
}
show_basic_lite(){
if [[ "${ipinfo[status]:-}" == disabled ]];then
[[ "$YY" == cn ]]&&print -r -- "一、基础信息（无可用的地理资料）"||print -r -- "1. Basic information (no geographic observation available)"
return 0
fi
print -r -- "${sbasic[title_lite]}"
typeset continent=""
[[ -n ${ipinfo[continent]} && ${ipinfo[continent]} != "null" ]]&&continent="${ipinfo[continent]}"
report_basic_lines ipinfo "$continent"
}
# Basic-information lines from the associative array NAME (maxmind or ipinfo);
# CONTINENT is that source's preformatted continent text. Empty or "null" values
# are omitted.
report_basic_lines(){
typeset -A basic=("${(@kvP)${:-${1}[@]}}")
typeset continent="$2" city_info="" part
if [[ -n ${basic[asn]} && ${basic[asn]} != "null" ]];then
print -r -- "$Font_Cyan${sbasic[asn]}${Font_Green}AS${basic[asn]}$Font_Suffix"
print -r -- "$Font_Cyan${sbasic[org]}$Font_Green${basic[org]}$Font_Suffix"
else
print -r -- "$Font_Cyan${sbasic[asn]}${sbasic[noasn]}$Font_Suffix"
fi
if [[ -n ${basic[dms]} && -n ${basic[map]} && ${basic[dms]} != "null" && ${basic[map]} != "null" ]];then
print -r -- "$Font_Cyan${sbasic[location]}$Font_Green${basic[dms]}$Font_Suffix"
print -r -- "$Font_Cyan${sbasic[map]}$Font_U$Font_Green${basic[map]}$Font_Suffix"
fi
for part in "${basic[sub]}" "${basic[city]}" "${basic[post]}";do
[[ -n $part && $part != "null" ]]&&city_info+="${city_info:+, }$part"
done
if [[ -n $city_info ]];then
print -r -- "$Font_Cyan${sbasic[city]}$Font_Green$city_info$Font_Suffix"
fi
if [[ -n ${basic[countrycode]} && ${basic[countrycode]} != "null" ]];then
print -rn -- "$Font_Cyan${sbasic[country]}$Font_Green[${basic[countrycode]}]${basic[country]}$Font_Suffix"
if [[ -n $continent ]];then
print -r -- "$Font_Green, $continent$Font_Suffix"
else
print
fi
elif [[ -n $continent ]];then
print -r -- "$Font_Cyan${sbasic[continent]}$Font_Green$continent$Font_Suffix"
fi
if [[ -n ${basic[regcountrycode]} && ${basic[regcountrycode]} != "null" ]];then
print -r -- "$Font_Cyan${sbasic[regcountry]}$Font_Green[${basic[regcountrycode]}]${basic[regcountry]}$Font_Suffix"
fi
if [[ -n ${basic[timezone]} && ${basic[timezone]} != "null" ]];then
print -r -- "$Font_Cyan${sbasic[timezone]}$Font_Green${basic[timezone]}$Font_Suffix"
fi
case "$(report_ip_type_key "${basic[countrycode]}" "${basic[regcountrycode]}")" in
type0)print -r -- "$Font_Cyan${sbasic[type]}$Back_Green$Font_B$Font_White${sbasic[type0]}$Font_Suffix" ;;
type1)print -r -- "$Font_Cyan${sbasic[type]}$Back_Red$Font_B$Font_White${sbasic[type1]}$Font_Suffix"
esac
}
# The sbasic label key for COUNTRY versus REGISTERED_COUNTRY: type0 (native,
# geo-consistent) when they match, type1 (broadcast, geo-discrepant) when both
# are known and differ. Returns 1 with no output when either is unknown, since a
# missing registered country is no evidence of a discrepancy.
report_ip_type_key(){
[[ -n $1 && $1 != null && -n $2 && $2 != null ]]||return 1
[[ $1 == $2 ]]&&print -rn -- type0||print -rn -- type1
}
show_mail(){
print -r -- "${smail[title]}"
if [ ${smail[local]} -eq 1 ];then
print -r -- "$Font_Cyan${smail[port]}$Font_Suffix${smail[yes]}"
elif [ ${smail[local]} -eq 2 ];then
print -r -- "$Font_Cyan${smail[port]}$Font_Suffix${smail[occupied]}"
else
print -r -- "$Font_Cyan${smail[port]}$Font_Suffix${smail[no]}"
fi
if [ ${smail[remote]} -eq 1 ];then
print -rn -- "$Font_Cyan${smail[provider]}$Font_Suffix"
for service in "${services[@]}";do
print -rn -- "${smail[$service]}"
done
echo ""
else
print -r -- "$Font_Cyan${smail[provider]}${smail[blocked]}$Font_Suffix"
fi
}
show_dnsbl(){
print -r -- "${smail[sdnsbl]}"
if [[ -n "${smail[blacklisted_zones]}" ]];then
if [[ "$YY" == "cn" ]];then
print -r -- "${Font_Red}黑名单命中：${smail[blacklisted_zones]}${Font_Suffix}"
else
print -r -- "${Font_Red}Blacklisted by: ${smail[blacklisted_zones]}${Font_Suffix}"
fi
if [[ "${smail[blacklisted_zones]}" == *"dnsbl-2.uceprotect.net"* ||
      "${smail[blacklisted_zones]}" == *"dnsbl-3.uceprotect.net"* ]];then
if [[ "$YY" == "cn" ]];then
print -r -- "${Font_Yellow}说明：UCEPROTECT Level 2/3 是网段／ASN 级记录，不等于这个单独 IP 曾发送垃圾邮件。${Font_Suffix}"
else
print -r -- "${Font_Yellow}Note: UCEPROTECT Level 2/3 are netblock/ASN-level listings, not proof that this individual IP sent spam.${Font_Suffix}"
fi
fi
fi
if [[ -n "${smail[marked_zones]}" ]];then
if [[ "$YY" == "cn" ]];then
print -r -- "${Font_Yellow}其他标记：${smail[marked_zones]}${Font_Suffix}"
else
print -r -- "${Font_Yellow}Other listings: ${smail[marked_zones]}${Font_Suffix}"
fi
fi
}
show_tail(){
print -r -- "${(l:72::=:)}"
print -r -- "$Font_I${stail[thanks]} $Font_Suffix"
echo -e ""
}
