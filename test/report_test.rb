# frozen_string_literal: true

require_relative "support/reporter_test_case"

class ReportTest < ReporterTestCase
  parallelize_me!

  def test_failed_sources_remain_in_all_applicable_matrices_in_both_languages
    probe = <<~'ZSH'
      source "$1"
      source "$2"
      shift 2
      while (( $# ));do
        (
          YY="$1"
          typeset -A stype sscore sfactor ipinfo ipregistry ipqs ipapi ip2location abuseipdb scamalytics ipdata dbip ipwhois
          stype[title]=Types sscore[title]=Scores sfactor[title]=Factors
          ipinfo[status]=invalid_response ipregistry[status]=not_configured
          ipqs[status]=official_insufficient_credits ipqs[source]=official_api
          ipapi[status]=tls_error ip2location[status]="$2" abuseipdb[status]=http_403
          scamalytics[status]=cloudflare_blocked ipdata[status]="$3"
          dbip[status]=daily_quota_exhausted ipwhois[status]=rate_limited
          show_type
          show_score
          show_factor
        )
        print -r -- "@@case@@"
        shift 3
      done
    ZSH
    relay_states = [["timeout", "network_error"], ["skipped_relay_cloudflare_blocked", "skipped_relay_rate_limited"]]
    cases = %w[cn en].product(relay_states)
    outputs = zsh!(probe, REPUTATION_REPORT, TERMINAL_LIBRARY, *cases.flatten).split("@@case@@\n")
    assert_equal cases.length, outputs.length
    cases.zip(outputs).each do |(language, states), stdout|
      paused = states.first.start_with?("skipped_")
      types, scores, factors = stdout.split(/Scores\n|Factors\n/)
      assert_includes scores, language == "cn" ? "公开示例/上游报日限额" : "public demo/upstream daily limit"
      assert_match(/\|\s+#{language == "cn" ? "限流" : "rate limit"}\s*(?:\||$)/, factors)
      %w[IPinfo Ipregistry IPQS ipapi.is IP2Location AbuseIPDB].each { |name| assert_includes types, name }
      %w[IP2Location Scamalytics ipapi.is AbuseIPDB IPQS DB-IP].each { |name| assert_includes scores, name }
      %w[IP2Location ipapi.is Ipregistry IPQS Scamalytics ipdata IPinfo IPWHOIS].each { |name| assert_includes factors, name }
      [types, scores, factors].each do |table|
        assert_includes table, language == "cn" ? "TLS 握手失败" : "TLS handshake failed"
        assert_includes table, language == "cn" ? "中继封锁/暂停" : "relay blocked/skipped" if paused
        refute_match(/低风险|Low risk|\|\s+(?:是|否|Yes|No|0)\s*(?:\||$)/, table)
        assert_aligned_table(table)
      end
      assert_includes factors, language == "cn" ? "中继限流/暂停" : "relay limited/skipped" if paused
    end
  end

  def test_ipqs_unknown_attempt_is_visible_without_becoming_available
    probe = <<~'ZSH'
      source "$1"
      source "$2"
      YY=en
      typeset -A sscore ipinfo ipregistry ipqs ipapi ip2location abuseipdb scamalytics dbip
      sscore[title]=Scores ipqs[status]=unknown ipqs[source]=official_api
      show_score
    ZSH
    stdout, stderr, status = zsh(probe, REPUTATION_REPORT, TERMINAL_LIBRARY)
    assert status.success?, stderr
    assert_empty stderr
    assert_includes stdout, "IPQS"
    assert_includes stdout, "official/failed"
    refute_includes stdout, "official/available"
  end

  def test_browser_fallback_and_account_restriction_are_distinct_in_both_languages
    probe = <<~'ZSH'
      source "$1"
      source "$2"
      typeset -A stype sscore sfactor dbip ipapi
      stype[title]=Types sscore[title]=Scores sfactor[title]=Factors
      dbip[status]=ok dbip[source]=public_page dbip[risk]=low
      ipapi[status]=ok ipapi[risk_status]=account_restricted ipapi[mode]=anonymous
      ipapi[primary_status]=account_restricted
      for YY in cn en;do
        show_type
        show_score
        show_factor
        print -r -- "@@case@@"
      done
    ZSH
    outputs = zsh!(probe, REPUTATION_REPORT, TERMINAL_LIBRARY).split("@@case@@\n")
    assert_equal 2, outputs.length
    %w[cn en].zip(outputs).each do |language, output|
      assert_includes output, language == "cn" ? "网络备援/可用" : "network fallback/available"
      assert_includes output, language == "cn" ? "账户受限" : "account restricted"
      assert_includes output, "ipapi.is"
      types, scores, factors = output.split(/Scores\n|Factors\n/)
      [types, scores, factors].each do |table|
        assert_includes table, language == "cn" ? "账户受限" : "account restricted"
        assert_aligned_table(table)
      end
    end
  end

  # Every failure keeps its own status in the ipapi.is factor column, with no
  # values borrowed from another state; only a full keyed answer fills Proxy.
  def test_ipapi_factor_column_survives_anonymous_rate_limited_and_failed_queries
    probe = <<~'ZSH'
      source "$1"
      source "$2"
      shift 2
      while (( $# ));do
        YY="$1"
        typeset -A sfactor=([title]=Factors) ipqs=([proxy]=false) ipapi=([status]="$2" [mode]="$3" [credential_mode]="$4")
        shift 4
        if [[ "${ipapi[status]}" == ok ]];then
          if [[ "${ipapi[mode]}" == anonymous ]];then
            ipapi[risk_status]=not_provided
          else
            ipapi[risk_status]=ok ipapi[proxy]=false
          fi
        fi
        show_factor
        print -r -- "@@case@@"
      done
    ZSH
    cases = {
      ["cn", "ok", "anonymous", "anonymous"] => "未提供风险",
      ["en", "ok", "anonymous", "anonymous"] => "risk not supplied",
      ["cn", "rate_limited", "", "key"] => "限流",
      ["en", "rate_limited", "", "key"] => "rate limit",
      ["cn", "network_error", "", "key"] => "连接失败",
      ["cn", "tls_error", "", "key"] => "TLS 握手失败",
      ["en", "tls_error", "", "key"] => "TLS handshake failed",
      ["cn", "timeout", "", "key"] => "连接超时",
      ["cn", "invalid_response", "", "key"] => "响应格式异常",
      ["cn", "tls_verification_failed", "", "key"] => "TLS 证书验证失败",
      ["en", "tls_verification_failed", "", "key"] => "TLS certificate rejected",
      ["cn", "ok", "full", "key"] => "可用",
      ["en", "ok", "full", "key"] => "available"
    }
    outputs = zsh!(probe, REPUTATION_REPORT, TERMINAL_LIBRARY, *cases.keys.flatten).split("@@case@@\n")
    assert_equal cases.length, outputs.length
    cases.zip(outputs).each do |(args, expected), stdout|
      assert_match(/(?:参数|Field)\s+\|.*ipapi\.is.*IPQS/, stdout, args.inspect)
      assert_match(/(?:查询状态|Status)\s+\|\s+#{Regexp.escape(expected)}\s+\|/, stdout, args.inspect)
      refute_match(/^ipapi\.is[：:]/, stdout)
      assert_aligned_table(stdout)
      if args[2] == "full"
        assert_match(/(?:代理|Proxy)\s+\|\s+(?:否|No)\s+\|/, stdout, args.inspect)
      else
        assert_match(/(?:代理|Proxy)\s+\|\s+-\s+\|/, stdout, args.inspect)
      end
    end
  end

  # Each provider status has its own label in both languages; anything unmapped
  # reads as a failure, never as available, and only `ok` is green.
  def test_every_query_status_has_its_own_label_in_both_languages
    labels = {
      "ok" => %w[可用 available],
      "upstream_insufficient_credits" => ["额度用完", "no credit"],
      "official_insufficient_credits" => ["额度用完", "no credit"],
      "rate_limited" => ["限流", "rate limit"],
      "daily_quota_exhausted" => ["上游报日限额", "upstream daily limit"],
      "account_restricted" => ["账户受限", "account restricted"],
      "invalid_api_key" => ["密钥无效/停用", "invalid/disabled key"],
      "skipped_relay_cloudflare_blocked" => ["中继封锁/暂停", "relay blocked/skipped"],
      "skipped_relay_rate_limited" => ["中继限流/暂停", "relay limited/skipped"],
      "not_provided" => ["未提供风险", "risk not supplied"],
      "not_applicable_target" => ["不支持指定 IP", "explicit target unsupported"],
      "ip_mismatch" => ["出口与目标不符", "egress/target mismatch"],
      "not_applicable_family" => ["不支持此 IP 类型", "address family unsupported"],
      "network_error" => ["连接失败", "connection failed"],
      "timeout" => ["连接超时", "connection timed out"],
      "tls_error" => ["TLS 握手失败", "TLS handshake failed"],
      "tls_verification_failed" => ["TLS 证书验证失败", "TLS certificate rejected"],
      "invalid_response" => ["响应格式异常", "invalid response"],
      "http_403" => ["HTTP 403", "HTTP 403"],
      "cloudflare_blocked" => ["Cloudflare 阻挡", "Cloudflare blocked"],
      "not_configured" => ["未配置", "not set"],
      "disabled" => ["未选择", "not selected"],
      "http_500" => ["查询失败", "failed"],
      "unknown" => ["查询失败", "failed"]
    }
    probe = <<~'ZSH'
      source "$1"; shift
      Font_Green='<green>' Font_Purple='<purple>' Font_Suffix='</>'
      for YY in cn en;do
        for query_state in "$@";do
          print -r -- "$(report_query_status "$query_state")"
          print -r -- "$(report_query_status "$query_state" direct_fallback)"
        done
      done
    ZSH
    lines = zsh!(probe, REPUTATION_REPORT, *labels.keys).lines(chomp: true)
    expected = [0, 1].flat_map do |language|
      fallback = language.zero? ? "网络备援/" : "network fallback/"
      labels.flat_map do |state, names|
        color = state == "ok" ? "<green>" : "<purple>"
        ["#{color}#{names[language]}</>", "#{color}#{fallback}#{names[language]}</>"]
      end
    end
    assert_equal expected, lines
  end

  def test_demo_risk_fields_are_visible_in_the_requested_sections_without_fake_scores
    probe = <<~'ZSH'
      setopt KSH_ARRAYS
      source "$1"
      source "$2"
      YY=cn
      typeset -A sscore sfactor cloudflare dbip ipwhois ipapi
      sscore[title]='三、风险评分' sfactor[title]='四、风险因子'
      cloudflare[status]=ok cloudflare[threats]='Phishing, Malware'
      cloudflare[threats_json]='["Phishing","Malware"]' dbip[status]=ok dbip[risk_status]=ok dbip[risk]=低风险
      ipwhois[status]=ok ipwhois[risk_status]=ok ipwhois[countrycode]=US ipapi[proxy]=true
      ipwhois[proxy]=false ipwhois[vpn]=true ipwhois[server]=true
      show_score
      show_factor
    ZSH
    stdout, stderr, status = zsh(probe, REPUTATION_REPORT, TERMINAL_LIBRARY)
    assert status.success?, stderr
    assert_empty stderr
    score, factors = stdout.split("四、风险因子", 2)
    assert_includes score, "三、风险评分"
    assert_match(/参数\s+\|\s+DB-IP/, score)
    assert_match(/分值\s+\|\s+-/, score)
    assert_match(/分段\/标签\s+\|\s+低风险/, score)
    refute_includes score, "Cloudflare"
    refute_includes score, "Phishing"
    assert_includes score, "公开示例/可用"
    assert_includes factors, "IPWHOIS"
    assert_match(/代理\s+\|\s+是\s+\|\s+否/, factors)
    assert_match(/VPN\s+\|\s+-\s+\|\s+是/, factors)
    assert_match(/查询状态\s+\|\s+可用\s+\|\s+可用/, factors)
    refute_match(/^(?:Cloudflare|DB-IP|ipapi\.is|IPWHOIS)[：:]/, stdout)
    refute_match(/Threat Score|不是“否”|原始风险等级/, stdout)
  end

  def test_cloudflare_context_never_implies_a_clean_ip_or_repeats_network_rows
    probe = <<~'ZSH'
      source "$1"
      source "$2"
      YY=en
      typeset -A sscore cloudflare
      sscore[title]='3. Risk Score'
      cloudflare[status]="$3" cloudflare[threats_json]="$4" cloudflare[network]="$5"
      show_cloudflare_basic
      show_score
    ZSH
    {
      ["ok", "null", ""] => "official/available",
      ["ok", "[]", ""] => "Threat categories: none listed",
      ["rate_limited", "null", "AS64500"] => "official/rate limit",
      ["not_configured", "null", "AS64500"] => "Cloudflare",
      ["invalid_response", "null", "AS64500"] => "Cloudflare"
    }.each do |arguments, expected|
      stdout = zsh!(probe, REPUTATION_REPORT, TERMINAL_LIBRARY, *arguments)
      assert_includes stdout, expected, arguments.inspect
      refute_includes stdout, "Threat categories", arguments.inspect unless arguments[1] == "[]"
      refute_includes stdout, "3. Risk Score"
      refute_match(/Threat Score|ASN|AS64500|Low/, stdout)
    end
  end

  def test_cloudflare_is_in_basic_information_for_both_report_routes_and_languages
    probe = reporter_functions("check_IP", "show_basic", "show_basic_lite", "report_basic_lines") + <<~'ZSH'
      setopt KSH_ARRAYS
      source "$1"
      source "$2"
      source "$5"
      YY="$3"
      fixture_basic_source="$4" mode_json=0 mode_output=0
      typeset -A sbasic stype sscore sfactor smail smailstatus maxmind ipinfo ip2location cloudflare dbip ipregistry scamalytics ipapi ipwhois abuseipdb ipdata ipqs ping0 ripestat shodan
      sbasic[title]='1. Basic Information (relay)' sbasic[title_lite]='1. Basic Information (fallback)'
      stype[title]='2. IP Type' sscore[title]='3. Risk Score' sfactor[title]='4. Risk Factors'
      scope_includes(){ [[ "$1" == reputation ]]; }
      for operation in show_head show_tail show_unavailable_sources \
        db_maxmind db_ipinfo db_ipregistry db_scamalytics db_ipapi db_ipwhois \
        db_dbip db_cloudflare db_abuseipdb db_ip2location db_ipdata db_ipqs db_ping0 \
        db_ripestat db_shodan;do
        functions[$operation]='return 0'
      done
      db_maxmind(){ basic_source="$fixture_basic_source"; maxmind[dms]=null; }
      db_ipinfo(){ ipinfo[status]=ok; ipinfo[dms]=null; }
      db_ip2location(){ ip2location[status]=ok; ip2location[susetype]=ISP; ip2location[score]=0; }
      db_dbip(){ dbip[status]=ok; dbip[risk_status]=ok; dbip[risk]=low; }
      db_cloudflare(){
        cloudflare[status]=ok cloudflare[threats]='Phishing, Malware'
        cloudflare[threats_json]='["Phishing","Malware"]'
        cloudflare[network]=AS9808 cloudflare[countrycode]=CN
        cloudflare[infrastructure]=isp cloudflare[org]='China Mobile Communications Group Co., Ltd.'
      }
      check_IP 198.51.100.23 4
    ZSH
    %w[cn en].product(%w[maxmind ipinfo]).each do |language, basic_source|
      stdout, stderr, status = zsh(probe, REPUTATION_REPORT, TERMINAL_LIBRARY, language, basic_source, File.join(ROOT, "providers", "selection.zsh"))
      assert status.success?, stderr
      assert_empty stderr
      basic, remaining = stdout.split("2. IP Type", 2)
      assert_includes basic, basic_source == "maxmind" ? "1. Basic Information (relay)" : "1. Basic Information (fallback)"
      assert_includes basic, "Cloudflare"
      assert_includes basic, "ASN=AS9808"
      assert_includes basic, language == "cn" ? "ASN所属地=CN" : "ASN country=CN"
      assert_includes basic, language == "cn" ? "ASN类型=isp" : "ASN type=isp"
      assert_includes basic, "China Mobile Communications Group Co., Ltd."
      assert_includes basic, "Phishing, Malware"
      refute_nil remaining
      assert_includes remaining, "3. Risk Score"
      refute_match(/Cloudflare|AS9808|ASN|Phishing|China Mobile/, remaining)
    end
  end

  def test_report_files_preserve_json_escapes_ansi_bytes_and_plain_layout
    value = "tab\tline\nterminal\e[31mred\e[0m"
    json = JSON.generate("value" => value)
    ansi = "  \e[32mfixture\e[0m  \nnext"
    formats = { "JSON" => json, "ansi" => ansi, "txt" => "  fixture  \nnext" }
    Dir.mktmpdir("ipquality-report-formats-") do |directory|
      formats.each do |extension, expected|
        path = File.join(directory, "report.#{extension}")
        stdout, stderr, status = write_report(path, json, ansi)
        assert status.success?, stderr
        assert_equal expected + "\n", File.binread(path)
        assert_equal 0o600, File.stat(path).mode & 0o777
        assert_empty stdout
        assert_empty stderr
      end
      assert_equal value, JSON.parse(File.read(File.join(directory, "report.JSON"))).fetch("value")
    end
  end

  # Native when the country and registered country match, broadcast when both
  # are known and differ, and no judgement at all when either is unknown.
  def test_ip_type_needs_both_countries_in_the_terminal_and_json
    probe = <<~'ZSH'
      source "$1"
      for YY in cn en;do
        set_language
        for pair in HK:HK HK:US HK: :HK;do
          maxmind=([countrycode]="${pair%%:*}" [regcountrycode]="${pair#*:}")
          line=$(clean_ansi "$(report_basic_lines maxmind "")"|grep -E "^(IP类型|IP Type)")
          query_scope=reputation basic_source=maxmind IP=198.51.100.23 shead[time_raw]=2026-08-23T00:00:00Z
          save_json
          print -r -- "$YY $pair|${line##*:  }|$(print -r -- "$ipjson"|jq -r '.Info.Type // "null"')"
        done
      done
    ZSH
    rows = zsh!(probe, SCRIPT).lines(chomp: true).map { |row| row.split("|").map(&:strip) }
    native = { "cn" => "原生IP", "en" => "Geo-consistent" }
    broadcast = { "cn" => "广播IP", "en" => "Geo-discrepant" }
    expected = %w[cn en].flat_map do |language|
      [["#{language} HK:HK", native[language]], ["#{language} HK:US", broadcast[language]],
       ["#{language} HK:", nil], ["#{language} :HK", nil]]
    end
    rows.zip(expected).each do |(key, line, json), (expected_key, label)|
      assert_equal expected_key, key
      if label
        assert_includes line.to_s, label, key
        assert_equal label, json, key
      else
        assert_empty line.to_s, key
        assert_equal "null", json, key
      end
    end
    assert_equal expected.size, rows.size
  end

  def test_json_report_keeps_types_full_addresses_and_unknown_states
    probe = <<~'ZSH'
      source "$1"
      set_language
      special=$'Example "Org" \\ relay\nsecond line'
      query_scope=reputation basic_source=maxmind
      IP=198.51.100.23 shead[time_raw]=2026-08-23T00:00:00Z
      maxmind=([status]=ok [org]="$special" [countrycode]=US [regcountrycode]=US)
      ipinfo=([status]=ok [susetype]="${stype[hosting]}")
      ipregistry=([status]=ok [susetype]="${stype[hosting]}" [scomtype]="${stype[hosting]}" [proxy]=false)
      ip2location=([status]=ok [susetype]="${stype[unknown]}" [score]=3)
      scamalytics[status]=invalid_response abuseipdb[status]=http_403 ipdata[status]=network_error
      ipqs=([status]=ok [score]=100 [source]=official_api [susetype]="${stype[hosting]}" [proxy]=true)
      ipapi=([status]=ok [risk]=$'High "quoted"' [mode]=full [ip]=198.51.100.23 [countrycode]=US)
      ipwhois=([status]=ok [countrycode]=US [asn]=64500 [org]='Example Network' [isp]='Example ISP'
        [timezone]=America/Los_Angeles [risk_status]=ok [proxy]=false [vpn]=true [tor]=false [server]=true)
      dbip=([status]=ok [ip]=198.51.100.23 [countrycode]=US [risk_status]=ok [threat_level]=low
        [country]='United States' [region]=California [city]='Example City')
      cloudflare=([status]=ok [ip]=198.51.100.23 [countrycode]=US [network]=AS64500 [org]='Example Network'
        [infrastructure]=hosting_provider [threats]='Phishing, Malware' [threats_json]='["Phishing", "Malware"]')
      ping0=([status]=verified [match]=true [organization]="$special" [org]="$special")
      ripestat=([status]=ok [prefix]=198.51.100.0/24 [origins]=AS64500)
      shodan=([status]=ok [ports]='22, 443' [port_count]=2 [hostname_count]=1 [vulnerability_count]=1 [tags]='vpn, edge')
      smail=([t]=2 [c]=1 [m]=0 [b]=1 [u]=0 [dnsbl_results]=$'dnsbl.example\tClean\nlisted.example\tBlacklisted')
      emit(){ save_json || exit 1; print -r -- "$ipjson" | jq -c .; }
      emit
      cloudflare[threats_json]=null
      emit
      basic_source=ipinfo
      ipinfo=([status]=ok [asn]=64501 [city]='Fallback City' [continent]=Asia [subcode]=stale)
      emit
      query_scope=mail services=(Gmail 163) smailstatus=([Gmail]=true)
      for port25 in 1 2 0;do smail[local]=$port25; emit; done
    ZSH
    report, no_threats, ipinfo_basic, *mail = zsh!(probe, SCRIPT).lines.map { |line| JSON.parse(line) }
    special = "Example \"Org\" \\ relay\nsecond line"
    {
      %w[Info Organization] => special, %w[Ping0 Organization] => special,
      %w[Type Source IPinfo] => "public demo widget", %w[Type Source Ipregistry] => "official API",
      %w[Type Source IPQS] => "official_api", %w[Type Status IP2LOCATION] => "ok",
      %w[Type Status AbuseIPDB] => "http_403", %w[Type Usage IP2LOCATION] => nil,
      %w[Score IPQS] => "100", %w[Score Cloudflare] => nil, %w[Score DBIP] => nil,
      %w[ScoreMeta IP2LOCATION Scale] => "0-99 potential risk", %w[ScoreMeta ipapi Band] => "High \"quoted\"",
      %w[ScoreMeta IPQS Band] => nil, %w[ScoreMeta IPQS Status] => "ok",
      %w[ScoreMeta Cloudflare Reason] => "numeric_score_not_provided",
      %w[ScoreMeta Cloudflare LegacyThreatScore] => "retired_constant_zero",
      %w[ScoreMeta DBIP Band] => "low", %w[ScoreMeta DBIP Source] => "public_demo",
      %w[ProviderStatus CheckPlaceMaxMind] => "ok", %w[ProviderStatus ipdata] => "network_error",
      %w[ProviderStatus IPWhois] => "ok", %w[ProviderStatus Cloudflare] => "ok", %w[ProviderStatus DBIP] => "ok",
      %w[ProviderContext DBIP City] => "Example City", %w[ProviderContext IPAPI Mode] => "full",
      %w[ProviderContext IPAPI CountryCode] => "US", %w[ProviderContext IPWhois ASN] => "64500",
      %w[ProviderContext Cloudflare ThreatCategories] => %w[Phishing Malware],
      %w[Factor CountryCode IPWhois] => "US", %w[Factor Proxy IPWhois] => false,
      %w[Factor VPN IPWhois] => true, %w[Factor Abuser IPWhois] => nil, %w[FactorMeta IPWhois Source] => "public_demo",
      %w[Factor Proxy IPQS] => true, %w[Factor Proxy Ipregistry] => false, %w[Factor VPN IPinfo] => nil,
      %w[Head IP] => "198.51.100.23", %w[Routing Prefix] => "198.51.100.0/24",
      %w[Exposure Ports] => [22, 443], %w[Exposure HostnameCount] => 1,
      %w[Mail DNSBlacklist Results dnsbl.example] => "Clean",
      %w[Mail DNSBlacklist Results listed.example] => "Blacklisted", %w[Mail Port25] => nil
    }.each do |path, expected|
      expected.nil? ? assert_nil(report.dig(*path), path.join(".")) : assert_equal(expected, report.dig(*path), path.join("."))
    end
    refute_nil report.dig("Type", "Usage", "IPQS")
    %w[DBIP IPAPI Cloudflare].each { |name| assert_equal report.dig("Head", "IP"), report.dig("ProviderContext", name, "IP") }
    refute report.key?("Media")
    # Missing Cloudflare threats stay unknown instead of becoming an empty list.
    assert_nil no_threats.dig("ProviderContext", "Cloudflare", "ThreatCategories")
    assert_equal({"Source" => "IPinfo public demo widget", "ASN" => "64501", "City" => "Fallback City",
      "SubCode" => nil, "ContinentCode" => nil, "Continent" => "Asia"},
      {"Source" => ipinfo_basic.dig("Info", "Source"), "ASN" => ipinfo_basic.dig("Info", "ASN"),
       "City" => ipinfo_basic.dig("Info", "City", "Name"), "SubCode" => ipinfo_basic.dig("Info", "City", "SubCode"),
       "ContinentCode" => ipinfo_basic.dig("Info", "Continent", "Code"),
       "Continent" => ipinfo_basic.dig("Info", "Continent", "Name")})
    # Port 25 reachable / unknown / blocked decides whether mail rows are known.
    assert_equal [[true, true, false], [nil, nil, nil], [false, false, false]],
      mail.map { |json| [json.dig("Mail", "Port25"), json.dig("Mail", "Gmail"), json.dig("Mail", "163")] }
  end

  # Terminal cells, not characters: ANSI (literal or decoded) is free, CJK and
  # full-width glyphs take two, narrow punctuation one, combining marks none.
  def test_display_width_counts_terminal_cells_through_ansi_unicode_and_whitespace
    probe = <<~'ZSH'
      setopt KSH_ARRAYS SH_WORD_SPLIT NO_CASE_MATCH
      source "$1"
      for value in 'abc' '中文' $'\033[31mA中\033[0m' ' A中 ' '\033[31mA中\033[0m' \
        '可用·直连备援' 'é' $'e\u0301' 'ＡB' '→'; do
        display_width "$value"; print -r -- "$REPLY"
      done
      terminal_table_cell $'\033[31m A中 \033[0m' 8; print -r -- '|'
      terminal_table_cell $'\033[32m可用·直连备援\033[0m' 16; print -r -- '|'
      calc_padding ' A中 ' 11
      print -r -- "${#PADDING}"
      [[ -o KSH_ARRAYS && -o SH_WORD_SPLIT && -o NO_CASE_MATCH ]]
    ZSH
    assert_equal ["3", "4", "3", "5", "3", "13", "1", "1", "3", "1",
      "\e[31m A中 \e[0m   |", "\e[32m可用·直连备援\e[0m   |", "3"],
      zsh!(probe, REPORT_TABLE_LIBRARY).lines(chomp: true)
  end

  def test_reputation_report_uses_provider_rows_without_the_fragile_score_bar
    report_probe = <<~'ZSH'
      setopt KSH_ARRAYS
      Font_Cyan='' Font_Suffix='' Font_B='' Font_Green='' Font_Red='' Font_Purple=''
      YY=cn
      typeset -A stype sscore sfactor sping0
      typeset -A ipinfo ipregistry ipapi ip2location abuseipdb scamalytics ipqs ipdata ping0 ripestat shodan
      stype[title]='二、IP类型属性'
      sscore[title]='三、风险评分'
      sfactor[title]='四、风险因子'
      ipinfo[susetype]='家宽'
      ip2location[score]=21
      ipapi[risk]='High'
      ipapi[proxy]=false
      ipqs[vpn]=true
      source "$2"
      source "$1"
      show_type
      show_score
      show_factor
    ZSH
    stdout, stderr, status = zsh(report_probe, REPUTATION_REPORT,
      TERMINAL_LIBRARY
    )
    assert status.success?, stderr
    assert_includes stdout, "IP2Location"
    assert_match(/参数\s+\|.*IP2Location.*ipapi\.is/, stdout)
    assert_includes stdout, "公开示例组件"
    assert_match(/分值\s+\|\s+21/, stdout)
    assert_includes stdout, "分段/标签"
    assert_includes stdout, "量表"
    assert_includes stdout, "0-99 potential"
    assert_includes stdout, "IPQS"
    assert_match(/分段\/标签\s+\|\s+-/, stdout)
    refute_includes stdout, "Scamalytics"
    refute_includes stdout, "未知"
    refute_includes stdout, "风险等级："
    refute_match(/IP2Location\s+分值=/, stdout)
    assert_operator stdout.lines.map { |line| line.chomp.length }.max, :<=, 80
    refute_includes stderr, "unrecognized modifier"
  end

  def test_reputation_tables_stay_single_block_and_align_after_ansi_highlighting
    report_probe = <<~'ZSH'
      setopt KSH_ARRAYS
      Font_B=$'\033[1m' Font_Red=$'\033[31m' Font_Green=$'\033[32m'
      Font_Yellow=$'\033[33m' Font_Purple=$'\033[35m' Font_Cyan=$'\033[36m'
      Font_White=$'\033[37m' Back_Red=$'\033[41m' Back_Green=$'\033[42m'
      Back_Yellow=$'\033[43m' Back_Purple=$'\033[45m' Font_Suffix=$'\033[0m'
      YY=cn
      typeset -A stype sscore sfactor
      typeset -A ipinfo ipregistry ipapi ip2location abuseipdb scamalytics ipqs ipdata dbip
      stype[title]='二、IP类型属性' sscore[title]='三、风险评分' sfactor[title]='四、风险因子'
      stype[isp]="   $Back_Green$Font_White$Font_B 家宽 $Font_Suffix   "
      stype[mobile]="   $Back_Green$Font_White$Font_B 手机 $Font_Suffix   "
      stype[hosting]="   $Back_Red$Font_White$Font_B 机房 $Font_Suffix   "
      sscore[low]="$Font_Green${Font_B}低风险$Font_Suffix"
      sscore[verylow]="$Font_Green${Font_B}极低风险$Font_Suffix"
      sscore[medium]="$Font_Yellow${Font_B}中风险$Font_Suffix"
      sscore[high]="$Font_Red${Font_B}高风险$Font_Suffix"
      ipinfo[susetype]="${stype[isp]}" ipinfo[scomtype]="${stype[isp]}"
      ipregistry[susetype]="${stype[hosting]}" ipregistry[scomtype]="${stype[hosting]}"
      ipqs[susetype]="${stype[hosting]}" ipqs[source]=official_api
      ipqs[status]=ok ipqs[query_route]=direct_fallback ipqs[primary_status]=tls_error
      dbip[status]=ok dbip[source]=public_page dbip[risk]=low
      ipapi[susetype]="${stype[isp]}" ipapi[scomtype]="${stype[isp]}"
      ip2location[susetype]="${stype[mobile]}" ip2location[scomtype]="${stype[mobile]}"
      abuseipdb[susetype]="${stype[isp]}"
      ip2location[score]=3 scamalytics[score]=3 ipapi[score]='0.00%' abuseipdb[score]=0
      ipapi[risk]="${sscore[verylow]}"
      ipqs[score]=87 ipqs[risk]="${sscore[high]}"
      ip2location[countrycode]=CN ipapi[countrycode]=CN ipregistry[countrycode]=CN
      ipqs[countrycode]=CN scamalytics[countrycode]=CN
      ipdata[countrycode]=CN ipinfo[countrycode]=CN
      ip2location[proxy]=false ipapi[proxy]=false ipregistry[proxy]=false
      ipqs[proxy]=true scamalytics[proxy]=false
      ipdata[proxy]=false ipinfo[proxy]=false
      ip2location[vpn]=false ipapi[vpn]=false ipregistry[vpn]=false
      ipqs[vpn]=true scamalytics[vpn]=false ipinfo[vpn]=false
      source "$2"
      source "$1"
      show_type
      show_score
      show_factor
    ZSH
    stdout, stderr, status = zsh(report_probe, REPUTATION_REPORT, TERMINAL_LIBRARY
    )

    assert status.success?, stderr
    assert_includes stdout, "\e[32m\e[1m否"
    assert_includes stdout, "\e[31m\e[1m是"
    refute_includes stdout, "\\033["
    plain = stdout.gsub(/\e\[[0-9;]*m/, "")
    assert_match(/^分段\/标签\s+\|/, plain)
    assert_match(/参数\s+\|.*Ipregistry.*IPQS.*ipapi\.is/, plain)
    refute_includes plain, "分段／标签"
    refute_includes plain, "—"
    score_row = plain.lines.find { |line| line.start_with?("分值") }
    refute_nil score_row
    assert_equal ["分值", "3", "3", "0.00%", "0", "87", "-"], score_row.split("|").map(&:strip)
    sections = [
      plain[/二、IP类型属性\n(.*?)三、风险评分\n/m, 1],
      plain[/三、风险评分\n(.*?)四、风险因子\n/m, 1],
      plain[/四、风险因子\n(.*)\z/m, 1]
    ]
    sections.each do |section|
      refute_nil section
      assert_aligned_table(section)
    end
    source_status = sections[1].lines.find { |line| line.start_with?("来源/状态") }
    assert_equal ["网络备援/可用", "网络备援/可用"], source_status.split("|").last(2).map(&:strip)
    [sections[0], sections[2]].each { |section| assert_includes section, "网络备援/可用" }
    refute_includes plain, "直连备援"
    refute_includes plain, "网页备援"
    assert_equal 1, sections[0].lines.count { |line| line.start_with?("参数") }
    assert_equal 1, sections[1].lines.count { |line| line.start_with?("参数") }
    assert_equal 1, sections[2].lines.count { |line| line.start_with?("参数") }
    assert_match(/参数\s+\|.*Ipregistry.*IPQS.*Scamalytics/, sections[2])
    assert_operator plain.lines.map { |line| line.chomp.length }.max, :<=, 130
    assert_empty stderr
  end

  def test_ping0_routing_and_shodan_share_one_compact_observation_section
    context_probe = <<~'ZSH'
      setopt KSH_ARRAYS
      Font_B='' Font_Red='' Font_Green='' Font_Purple='' Font_Cyan='' Font_Suffix=''
      YY=cn
      typeset -A ping0 ripestat shodan sping0
      ping0[status]=verified ping0[match]=true ping0[location]='东京'
      ping0[asn]=AS64500 ping0[org]='Example Network'
      ripestat[status]=announced ripestat[prefix]='198.51.100.0/24' ripestat[origins]=AS64500
      shodan[status]=ok shodan[ports]='22, 443' shodan[port_count]=2
      shodan[hostname_count]=1
      shodan[vulnerability_count]=1 shodan[tags]='vpn'
      source "$2"
      source "$1"
      show_network_context
    ZSH
    stdout, stderr, status = zsh(context_probe, REPUTATION_REPORT, TERMINAL_LIBRARY
    )

    assert status.success?, stderr
    assert_equal 4, stdout.lines.length
    assert_equal 1, stdout.scan("五、官方网络观测").length
    refute_includes stdout, "Cloudflare"
    refute_includes stdout, "IPWHOIS"
    assert_includes stdout, "Ping0：已核对"
    assert_includes stdout, "RIPEstat：状态=已宣告 | 前缀=198.51.100.0/24"
    assert_includes stdout, "Shodan：端口=22, 443"
    assert_includes stdout, "主机名数量=1"
    refute_includes stdout, "Ping0 官方公开观测"
    refute_includes stdout, "官方路由观测（RIPEstat"
    assert_empty stderr
  end

  def test_cloudflare_dbip_and_ipwhois_stay_out_of_section_five
    context_probe = <<~'ZSH'
      setopt KSH_ARRAYS
      Font_B='' Font_Red='' Font_Green='' Font_Purple='' Font_Cyan='' Font_Suffix=''
      YY=cn
      typeset -A ipapi ipwhois cloudflare dbip ping0 ripestat shodan sping0
      dbip[status]=ok dbip[countrycode]=US dbip[city]='Example City'
      ipapi[mode]=anonymous ipapi[anonymous_asn]='AS64500 Example ISP'
      ipapi[anonymous_company]='Example ISP' ipapi[anonymous_country]='United States'
      ipapi[anonymous_city]='Example City' ipapi[anonymous_timezone]='America/Los_Angeles'
      ipwhois[status]=ok ipwhois[countrycode]=US ipwhois[asn]=64500
      ipwhois[org]='Example Network' ipwhois[isp]='Example ISP' ipwhois[timezone]='America/Los_Angeles'
      cloudflare[status]=ok cloudflare[countrycode]=US cloudflare[network]=AS64500
      cloudflare[org]='Example Network' cloudflare[infrastructure]=hosting_provider
      cloudflare[threats]='Phishing, Malware'
      source "$2"
      source "$1"
      show_network_context
    ZSH
    stdout, stderr, status = zsh(context_probe, REPUTATION_REPORT, TERMINAL_LIBRARY
    )

    assert status.success?, stderr
    assert_equal 2, stdout.lines.length
    assert_includes stdout, "ipapi.is：匿名最小响应 | ASN=AS64500 Example ISP"
    refute_includes stdout, "ipwho.is"
    refute_includes stdout, "IPWHOIS"
    refute_includes stdout, "Cloudflare"
    refute_includes stdout, "DB-IP"
    refute_includes stdout, "风险评分"
    assert_empty stderr
  end

  def test_unavailable_sources_stay_compact_while_ipqs_keeps_a_visible_status_column
    report_probe = <<~'ZSH'
      setopt KSH_ARRAYS
      Font_Cyan='' Font_Suffix='' Font_B='' Font_Green='' Font_Red='' Font_Purple=''
      YY=cn
      typeset -A maxmind ipinfo ipregistry ipapi ip2location abuseipdb scamalytics ipdata ipqs ping0 ripestat shodan sping0 sscore
      sscore[title]='三、风险评分'
      ipregistry[status]=not_configured
      ping0[status]=unknown
      ipqs[status]=upstream_insufficient_credits
      ipqs[source]=check_place_relay
      maxmind[status]=cloudflare_blocked ip2location[status]=cloudflare_blocked
      abuseipdb[status]=cloudflare_blocked scamalytics[status]=cloudflare_blocked ipdata[status]=cloudflare_blocked
      shodan[status]=not_found
      source "$2"
      source "$1"
      show_score
      show_network_context
      show_unavailable_sources
      scamalytics[source]=public_demo
      show_unavailable_sources
    ZSH
    stdout, stderr, status = zsh(report_probe, REPUTATION_REPORT,
      TERMINAL_LIBRARY
    )

    assert status.success?, stderr
    assert_includes stdout, "IPQS"
    assert_includes stdout, "来源/状态"
    assert_includes stdout, "中继/额度用完"
    assert_includes stdout, "五、官方网络观测"
    assert_includes stdout, "Shodan：无公开记录（不等于无风险）"
    summary = stdout.lines[-2]
    assert_includes summary, "本次无可用资料（不等于低风险）"
    assert_includes summary, "RIPEstat"
    assert_includes summary, "Check.Place 被 Cloudflare 阻挡（MaxMind、IP2Location、AbuseIPDB、Scamalytics、ipdata）"
    refute_includes summary, "Check.Place/MaxMind、IP2Location"
    refute_includes summary, "IPQualityScore"
    refute_includes summary, "Shodan"
    refute_includes summary, "Ipregistry"
    public_demo_summary = stdout.lines.last
    assert_includes public_demo_summary, "Scamalytics"
    assert_includes public_demo_summary, "Check.Place 被 Cloudflare 阻挡（MaxMind、IP2Location、AbuseIPDB、ipdata）"
    refute_includes public_demo_summary, "AbuseIPDB、Scamalytics、ipdata"
    refute_includes stdout, "状态：unknown"
    refute_includes stdout, "风险分数："
    assert_empty stderr
  end

  # The retry note sorts TLS-retried sources by their final status. Routing and
  # exposure failures name their status in the unavailable-source line.
  def test_transport_retry_note_and_routing_failures_read_in_both_languages
    probe = <<~'ZSH'
      source "$1"; shift
      while (( $# ));do
        YY="$1" retried="$2" ripe="$3" exposure="$4" ports="$5"
        shift 5
        set_language
        transport_retry=(${=retried})
        ipapi=([status]=tls_error)
        ripestat=([status]="$ripe" [prefix]=198.51.100.0/24)
        shodan=([status]="$exposure" [ports]="$ports")
        clean_ansi "$(show_unavailable_sources)"
        print -r -- "--"
      done
    ZSH
    cases = [
      [%w[cn ipapi\ ripestat\ shodan announced available 22], [
        "首轮 TLS 握手失败的 3 个来源已在同一通路、同一目标重试一次：已回应 RIPEstat、Shodan InternetDB；仍连接失败 ipapi.is"]],
      [%w[en ipapi\ ripestat\ shodan announced available 22], [
        "3 source(s) whose first TLS handshake failed were retried once on the same route and target: " \
        "answered RIPEstat, Shodan InternetDB; still failing ipapi.is"]],
      [["en", "ripestat shodan", "tls_error", "timeout", ""], [
        "2 source(s) whose first TLS handshake failed were retried once on the same route and target: " \
        "answered none; still failing RIPEstat, Shodan InternetDB",
        "RIPEstat (TLS handshake failed)", "Shodan InternetDB (connection timed out)"]],
      [["cn", "ripestat", "tls_error", "not_found", ""], [
        "首轮 TLS 握手失败的 1 个来源已在同一通路、同一目标重试一次：已回应 无；仍连接失败 RIPEstat", "RIPEstat (TLS 握手失败)"]],
      [["en", "", "rate_limited", "network_error", ""], ["RIPEstat (rate limit)", "Shodan InternetDB (connection failed)"]]
    ]
    outputs = zsh!(probe, SCRIPT, *cases.flat_map(&:first)).split("--\n")
    assert_equal cases.length, outputs.length
    cases.zip(outputs).each do |(arguments, expected), output|
      expected.each { |text| assert_includes output, text, arguments.inspect }
      refute_match(/retried once|重试一次/, output) if arguments[1].empty?
      refute_includes output, "Shodan InternetDB (" if arguments[3] == "not_found"
      refute_includes output, "RIPEstat (" if arguments[2] == "announced"
    end
  end

  def test_ipqs_failure_status_does_not_suppress_successful_provider_results
    report_probe = <<~'ZSH'
      setopt KSH_ARRAYS
      Font_Cyan='' Font_Suffix='' Font_B='' Font_Green='' Font_Red='' Font_Purple=''
      YY=cn
      typeset -A sscore sfactor
      typeset -A ipinfo ipregistry ipapi ip2location abuseipdb scamalytics ipqs ipdata
      sscore[title]='三、风险评分' sfactor[title]='四、风险因子'
      ip2location[score]=3 ip2location[countrycode]=US ip2location[proxy]=false
      scamalytics[score]=4 scamalytics[countrycode]=US scamalytics[vpn]=false
      abuseipdb[score]=2
      ipdata[countrycode]=US ipdata[server]=false
      ipqs[source]=official_api ipqs[status]=official_insufficient_credits
      source "$2"
      source "$1"
      show_score
      show_factor
    ZSH
    stdout, stderr, status = zsh(report_probe, REPUTATION_REPORT, TERMINAL_LIBRARY
    )

    assert status.success?, stderr
    assert_match(/参数\s+\|.*IP2Location.*Scamalytics.*AbuseIPDB.*IPQS/, stdout)
    assert_includes stdout, "官方/额度用完"
    assert_match(/参数\s+\|.*IP2Location.*Scamalytics.*ipdata/, stdout)
    assert_includes stdout, "分值"
    assert_includes stdout, "地区"
    assert_empty stderr
  end

  def test_basic_titles_name_the_relay_or_fallback_and_the_head_links_the_online_repository
    probe = 'source "$1"; YY="$2"; set_language; clean_ansi "${sbasic[title]}|${sbasic[title_lite]}|${shead[git]}"'
    {
      "cn" => "一、基础信息（Check.Place 中继；上游标注 MaxMind）|一、基础信息（IPinfo 公开示例组件）",
      "en" => "1. Basic Information (Check.Place relay; MaxMind-labeled upstream data)|" \
              "1. Basic Information (IPinfo public demo widget)"
    }.each do |language, titles|
      assert_equal "#{titles}|https://github.com/kratoszmx/ip-quality", zsh!(probe, SCRIPT, language), language
    end
  end

  def test_dnsbl_report_explains_aggregate_uceprotect_levels
    function_source = reporter_functions("show_dnsbl")

    report_probe = <<~'ZSH'
      typeset -A smail
      YY=cn Font_Red='' Font_Yellow='' Font_Cyan='' Font_Suffix=''
      smail[sdnsbl]='IP地址黑名单数据库：有效 422'
      smail[blacklisted_zones]='dnsbl-2.uceprotect.net, dnsbl-3.uceprotect.net'
      smail[marked_zones]=''
      eval "$1"
      show_dnsbl
    ZSH
    stdout, stderr, status = zsh(report_probe, function_source
    )

    assert status.success?, stderr
    assert_includes stdout, "dnsbl-2.uceprotect.net, dnsbl-3.uceprotect.net"
    assert_includes stdout, "网段／ASN 级记录"
    assert_includes stdout, "不等于这个单独 IP 曾发送垃圾邮件"
    assert_empty stderr
  end

  def test_report_writer_rejects_existing_files_links_and_missing_parents
    Dir.mktmpdir("ipquality-report-paths-") do |directory|
      existing = File.join(directory, "existing.txt")
      missing = File.join(directory, "must-not-exist.txt")
      symlink = File.join(directory, "link.txt")
      dangling = File.join(directory, "dangling.txt")
      File.write(existing, "keep me")
      File.symlink(existing, symlink)
      File.symlink(missing, dangling)

      [existing, symlink, dangling, File.join(directory, "absent", "report.txt")].each do |path|
        _stdout, stderr, status = write_report(path, "{}", "replacement")
        assert_equal 73, status.exitstatus, path
        assert_includes stderr, "cannot create the report path exclusively and safely"
        assert_equal "keep me", File.read(existing)
        refute File.exist?(missing)
      end
      assert File.symlink?(symlink)
      assert File.symlink?(dangling)
    end
  end

  def test_terminal_tables_use_independent_widths_and_reject_malformed_rows_silently
    probe = <<~'ZSH'
      setopt KSH_ARRAYS SH_WORD_SPLIT NO_CASE_MATCH
      source "$1"
      widths=$(terminal_table_widths 3 3 Name 地区 Status A $'\033[31m香港\033[0m' unknown)
      print -r -- "$widths"
      terminal_table_row "$widths" Name 地区 Status
      terminal_table_rule "$widths"
      terminal_table_row "$widths" A $'\033[31m香港\033[0m' unknown
      # Incomplete rows and invalid widths return 2 and print nothing.
      malformed=$(
        terminal_table_widths 3 0; print -rn -- $?
        terminal_table_widths 3 2 one; print -rn -- $?
        terminal_table_widths invalid 2 one two; print -rn -- $?
        terminal_table_row '3 4' one; print -rn -- $?
        terminal_table_row '3 -4' one two; print -rn -- $?
        terminal_table_rule '3 invalid'; print -rn -- $?
      )
      print -r -- "$malformed"
      [[ -o KSH_ARRAYS && -o SH_WORD_SPLIT && -o NO_CASE_MATCH ]]
    ZSH
    assert_equal "4 4 7\nName | 地区 | Status \n-----+------+--------\nA    | \e[31m香港\e[0m | unknown\n222222\n",
      zsh!(probe, REPORT_TABLE_LIBRARY)
  end

  private

  # Independent oracle for the fixture repertoire: CJK/full-width characters
  # use two cells, combining marks use none, and Latin/punctuation use one.
  # A lone row cannot prove alignment; include the last column in every row.
  def assert_aligned_table(output, minimum_rows: 2)
    rows = output.gsub(/\e\[[0-9;]*m/, "").lines.map(&:chomp).select { |line| line.include?("|") }
    assert_operator rows.length, :>=, minimum_rows, output
    widths = rows.map do |line|
      line.split("|", -1).map do |cell|
        cell.chars.sum do |char|
          if char.match?(/\p{M}/)
            0
          elsif char.match?(/[\p{Han}\p{Hiragana}\p{Katakana}\p{Hangul}\u3000-\u303f\uff01-\uff60\uffe0-\uffe6]/)
            2
          else
            1
          end
        end
      end
    end
    assert_equal 1, widths.uniq.length, rows.join("\n")
  end

  def write_report(path, json, ansi)
    probe = reporter_functions("open_report_output", "write_report_output", "close_report_output") + <<~'ZSH'
      source "$1"
      umask 000
      typeset outputfile="$2" ipjson="$3" YY=en
      typeset -i output_fd=-1
      write_report_output "$4" || exit $?
      close_report_output
      [[ $output_fd -eq -1 ]]
    ZSH
    zsh(probe, TERMINAL_LIBRARY, path, json, ansi)
  end
end
