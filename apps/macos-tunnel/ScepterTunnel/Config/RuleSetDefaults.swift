import Foundation

/// Curated remote `.srs` presets from Throne’s MetaCubeX catalog
/// (`srslist.h` on [throneproj/routeprofiles](https://github.com/throneproj/routeprofiles) `rule-set` branch)
/// plus route-profile extras from the [release](https://github.com/throneproj/routeprofiles/releases/tag/release)
/// / `profile` branch (Antizapret, Re-filter) and AdBlock.
///
/// Full Throne autocomplete list is ~2174 tags; we seed the useful defaults and
/// popular categories. Custom lists: Routing → Add URL.
enum RuleSetDefaults {
  /// Throne default mirror (`Mirrors::CLOUDFLARE` → testingcf.jsdelivr.net).
  static let preferredMirrorHost = "testingcf.jsdelivr.net"

  struct Preset: Equatable {
    var tag: String
    /// Canonical URL (Throne `srslist` / GitHub release form). Downloads rewrite
    /// `raw.githubusercontent.com` → jsDelivr (`testingcf`).
    var url: String
    var enabled: Bool
  }

  /// Seeded into SQLite on first launch / upgrade (disabled until enable + download).
  static let presets: [Preset] = [
    Preset(
      tag: "geoip-cn",
      url: "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/sing/geo/geoip/cn.srs",
      enabled: false
    ),
    Preset(
      tag: "geosite-cn",
      url: "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/sing/geo/geosite/cn.srs",
      enabled: false
    ),
    Preset(
      tag: "geosite-geolocation-cn",
      url: "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/sing/geo/geosite/geolocation-cn.srs",
      enabled: false
    ),
    Preset(
      tag: "geosite-geolocation-!cn",
      url: "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/sing/geo/geosite/geolocation-!cn.srs",
      enabled: false
    ),
    Preset(
      tag: "geosite-gfw",
      url: "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/sing/geo/geosite/gfw.srs",
      enabled: false
    ),
    Preset(
      tag: "geosite-greatfire",
      url: "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/sing/geo/geosite/greatfire.srs",
      enabled: false
    ),
    Preset(
      tag: "geosite-category-anticensorship",
      url: "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/sing/geo/geosite/category-anticensorship.srs",
      enabled: false
    ),
    Preset(
      tag: "geoip-ir",
      url: "https://raw.githubusercontent.com/Chocolate4U/Iran-sing-box-rules/rule-set/geoip-ir.srs",
      enabled: false
    ),
    Preset(
      tag: "geosite-ir",
      url: "https://raw.githubusercontent.com/Chocolate4U/Iran-sing-box-rules/rule-set/geosite-ir.srs",
      enabled: false
    ),
    Preset(
      tag: "geosite-category-ir",
      url: "https://raw.githubusercontent.com/Chocolate4U/Iran-sing-box-rules/rule-set/geosite-category-ir.srs",
      enabled: false
    ),
    Preset(
      tag: "geoip-ru",
      url: "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/sing/geo/geoip/ru.srs",
      enabled: false
    ),
    Preset(
      tag: "geosite-ru",
      url: "https://raw.githubusercontent.com/hiddify/hiddify-geo/rule-set/country/geosite-ru.srs",
      enabled: false
    ),
    Preset(
      tag: "geosite-category-ru",
      url: "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/sing/geo/geosite/category-ru.srs",
      enabled: false
    ),
    Preset(
      tag: "geosite-ru-available-only-inside",
      url: "https://raw.githubusercontent.com/runetfreedom/russia-v2ray-rules-dat/release/sing-box/rule-set-geosite/geosite-ru-available-only-inside.srs",
      enabled: false
    ),
    Preset(
      tag: "geoip-ru-blocked",
      url: "https://raw.githubusercontent.com/runetfreedom/russia-v2ray-rules-dat/release/sing-box/rule-set-geoip/geoip-ru-blocked.srs",
      enabled: false
    ),
    Preset(
      tag: "geosite-ru-blocked",
      url: "https://raw.githubusercontent.com/runetfreedom/russia-v2ray-rules-dat/release/sing-box/rule-set-geosite/geosite-ru-blocked.srs",
      enabled: false
    ),
    Preset(
      tag: "geoip-private",
      url: "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/sing/geo/geoip/private.srs",
      enabled: false
    ),
    Preset(
      tag: "geosite-private",
      url: "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/sing/geo/geosite/private.srs",
      enabled: false
    ),
    Preset(
      tag: "geosite-category-ads",
      url: "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/sing/geo/geosite/category-ads.srs",
      enabled: false
    ),
    Preset(
      tag: "geosite-category-ads-all",
      url: "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/sing/geo/geosite/category-ads-all.srs",
      enabled: false
    ),
    Preset(
      tag: "geoip-google",
      url: "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/sing/geo/geoip/google.srs",
      enabled: false
    ),
    Preset(
      tag: "geosite-google",
      url: "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/sing/geo/geosite/google.srs",
      enabled: false
    ),
    Preset(
      tag: "geoip-telegram",
      url: "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/sing/geo/geoip/telegram.srs",
      enabled: false
    ),
    Preset(
      tag: "geosite-telegram",
      url: "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/sing/geo/geosite/telegram.srs",
      enabled: false
    ),
    Preset(
      tag: "geoip-netflix",
      url: "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/sing/geo/geoip/netflix.srs",
      enabled: false
    ),
    Preset(
      tag: "geosite-netflix",
      url: "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/sing/geo/geosite/netflix.srs",
      enabled: false
    ),
    Preset(
      tag: "geosite-youtube",
      url: "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/sing/geo/geosite/youtube.srs",
      enabled: false
    ),
    Preset(
      tag: "geoip-facebook",
      url: "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/sing/geo/geoip/facebook.srs",
      enabled: false
    ),
    Preset(
      tag: "geosite-facebook",
      url: "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/sing/geo/geosite/facebook.srs",
      enabled: false
    ),
    Preset(
      tag: "geosite-instagram",
      url: "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/sing/geo/geosite/instagram.srs",
      enabled: false
    ),
    Preset(
      tag: "geosite-whatsapp",
      url: "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/sing/geo/geosite/whatsapp.srs",
      enabled: false
    ),
    Preset(
      tag: "geosite-meta",
      url: "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/sing/geo/geosite/meta.srs",
      enabled: false
    ),
    Preset(
      tag: "geoip-twitter",
      url: "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/sing/geo/geoip/twitter.srs",
      enabled: false
    ),
    Preset(
      tag: "geosite-twitter",
      url: "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/sing/geo/geosite/twitter.srs",
      enabled: false
    ),
    Preset(
      tag: "geosite-discord",
      url: "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/sing/geo/geosite/discord.srs",
      enabled: false
    ),
    Preset(
      tag: "geosite-tiktok",
      url: "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/sing/geo/geosite/tiktok.srs",
      enabled: false
    ),
    Preset(
      tag: "geosite-spotify",
      url: "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/sing/geo/geosite/spotify.srs",
      enabled: false
    ),
    Preset(
      tag: "geosite-reddit",
      url: "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/sing/geo/geosite/reddit.srs",
      enabled: false
    ),
    Preset(
      tag: "geosite-github",
      url: "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/sing/geo/geosite/github.srs",
      enabled: false
    ),
    Preset(
      tag: "geosite-openai",
      url: "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/sing/geo/geosite/openai.srs",
      enabled: false
    ),
    Preset(
      tag: "geosite-category-ai-!cn",
      url: "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/sing/geo/geosite/category-ai-!cn.srs",
      enabled: false
    ),
    Preset(
      tag: "geosite-category-ai-chat-!cn",
      url: "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/sing/geo/geosite/category-ai-chat-!cn.srs",
      enabled: false
    ),
    Preset(
      tag: "geosite-disney",
      url: "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/sing/geo/geosite/disney.srs",
      enabled: false
    ),
    Preset(
      tag: "geosite-hbo",
      url: "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/sing/geo/geosite/hbo.srs",
      enabled: false
    ),
    Preset(
      tag: "geosite-hulu",
      url: "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/sing/geo/geosite/hulu.srs",
      enabled: false
    ),
    Preset(
      tag: "geosite-primevideo",
      url: "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/sing/geo/geosite/primevideo.srs",
      enabled: false
    ),
    Preset(
      tag: "geosite-bahamut",
      url: "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/sing/geo/geosite/bahamut.srs",
      enabled: false
    ),
    Preset(
      tag: "geosite-bilibili",
      url: "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/sing/geo/geosite/bilibili.srs",
      enabled: false
    ),
    Preset(
      tag: "geosite-apple",
      url: "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/sing/geo/geosite/apple.srs",
      enabled: false
    ),
    Preset(
      tag: "geoip-microsoft",
      url: "https://raw.githubusercontent.com/Chocolate4U/Iran-sing-box-rules/rule-set/geoip-microsoft.srs",
      enabled: false
    ),
    Preset(
      tag: "geosite-microsoft",
      url: "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/sing/geo/geosite/microsoft.srs",
      enabled: false
    ),
    Preset(
      tag: "geoip-amazon",
      url: "https://raw.githubusercontent.com/Chocolate4U/Iran-sing-box-rules/rule-set/geoip-amazon.srs",
      enabled: false
    ),
    Preset(
      tag: "geosite-amazon",
      url: "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/sing/geo/geosite/amazon.srs",
      enabled: false
    ),
    Preset(
      tag: "geoip-cloudflare",
      url: "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/sing/geo/geoip/cloudflare.srs",
      enabled: false
    ),
    Preset(
      tag: "geosite-cloudflare",
      url: "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/sing/geo/geosite/cloudflare.srs",
      enabled: false
    ),
    Preset(
      tag: "geosite-steam",
      url: "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/sing/geo/geosite/steam.srs",
      enabled: false
    ),
    Preset(
      tag: "geosite-epicgames",
      url: "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/sing/geo/geosite/epicgames.srs",
      enabled: false
    ),
    Preset(
      tag: "geosite-twitch",
      url: "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/sing/geo/geosite/twitch.srs",
      enabled: false
    ),
    Preset(
      tag: "geosite-category-games",
      url: "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/sing/geo/geosite/category-games.srs",
      enabled: false
    ),
    Preset(
      tag: "geosite-line",
      url: "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/sing/geo/geosite/line.srs",
      enabled: false
    ),
    Preset(
      tag: "geosite-speedtest",
      url: "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/sing/geo/geosite/speedtest.srs",
      enabled: false
    ),
    Preset(
      tag: "geosite-category-speedtest",
      url: "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/sing/geo/geosite/category-speedtest.srs",
      enabled: false
    ),
    Preset(
      tag: "geosite-tld-!cn",
      url: "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/sing/geo/geosite/tld-!cn.srs",
      enabled: false
    ),
    Preset(
      tag: "geosite-category-scholar-!cn",
      url: "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/sing/geo/geosite/category-scholar-!cn.srs",
      enabled: false
    ),
    Preset(
      tag: "geosite-category-social-media-!cn",
      url: "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/sing/geo/geosite/category-social-media-!cn.srs",
      enabled: false
    ),
    Preset(
      tag: "scepter-adblocksingbox",
      url: "https://raw.githubusercontent.com/217heidai/adblockfilters/main/rules/adblocksingbox.srs",
      enabled: false
    ),
    Preset(
      tag: "antizapret",
      url: "https://github.com/savely-krasovsky/antizapret-sing-box/releases/latest/download/antizapret.srs",
      enabled: false
    ),
    Preset(
      tag: "refilter-domains",
      url: "https://github.com/1andrevich/Re-filter-lists/releases/latest/download/ruleset-domain-refilter_domains.srs",
      enabled: false
    ),
    Preset(
      tag: "refilter-ip",
      url: "https://github.com/1andrevich/Re-filter-lists/releases/latest/download/ruleset-ip-refilter_ipsum.srs",
      enabled: false
    ),
  ]

  /// Rewrite `raw.githubusercontent.com` → jsDelivr (Throne `get_jsdelivr_link`).
  static func mirroredURL(_ link: String, host: String = preferredMirrorHost) -> String {
    guard let url = URL(string: link), url.host == "raw.githubusercontent.com" else {
      return link
    }
    let parts = url.path.split(separator: "/").map(String.init)
    // /owner/repo/branch/path... → /gh/owner/repo@branch/path...
    guard parts.count >= 3 else { return link }
    let owner = parts[0]
    let repo = parts[1]
    let branch = parts[2]
    let rest = parts.dropFirst(3).joined(separator: "/")
    if rest.isEmpty {
      return "https://\(host)/gh/\(owner)/\(repo)@\(branch)"
    }
    return "https://\(host)/gh/\(owner)/\(repo)@\(branch)/\(rest)"
  }

  /// Suggest a sing-box tag from a remote `.srs` URL (Throne-ish filename heuristic).
  static func suggestedTag(forRemoteURL urlString: String) -> String {
    guard let url = URL(string: urlString) else { return "rule-set" }
    let name = url.lastPathComponent
    if name.lowercased().hasSuffix(".srs") {
      let base = String(name.dropLast(4))
      if !base.isEmpty { return base }
    }
    return "rule-set"
  }
}
