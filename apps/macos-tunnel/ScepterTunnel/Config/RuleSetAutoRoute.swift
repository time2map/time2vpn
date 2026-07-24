import Foundation

/// Throne-like semantics: enabling curated rule-sets must also wire `route.rules`
/// that reference those tags. Merely putting entries in `route.rule_set` does nothing
/// for traffic — matchers must list `rule_set: ["geosite-ru", …]` with an outbound.
///
/// Managed rules are named with the `[auto]` prefix and are rewritten whenever the
/// enabled set changes. User-authored rules (no `[auto]` prefix) are left intact.
enum RuleSetAutoRoute {
  static let managedPrefix = "[auto] "

  /// Ordered bundles (Throne Bypass_Russia / Bypass_China / ads / blocked lists).
  /// Earlier bundles win when sing-box evaluates `route.rules` top-down.
  static let bundles: [Bundle] = [
    Bundle(
      name: "Anticensorship → proxy",
      tags: ["geosite-category-anticensorship"],
      outbound: .proxy
    ),
    Bundle(
      name: "Bypass CN",
      tags: ["geoip-cn", "geosite-cn", "geosite-geolocation-cn"],
      outbound: .direct
    ),
    Bundle(
      name: "Bypass RU",
      tags: [
        "geoip-ru",
        "geosite-ru",
        "geosite-category-ru",
        "geosite-ru-available-only-inside",
      ],
      outbound: .direct
    ),
    Bundle(
      name: "RU blocked → proxy",
      tags: ["geoip-ru-blocked", "geosite-ru-blocked"],
      outbound: .proxy
    ),
    Bundle(
      name: "Bypass IR",
      tags: ["geoip-ir", "geosite-ir", "geosite-category-ir"],
      outbound: .direct
    ),
    Bundle(
      name: "Antizapret / Re-filter → proxy",
      tags: ["antizapret", "refilter-domains", "refilter-ip"],
      outbound: .proxy
    ),
    Bundle(
      name: "Block ads",
      tags: [
        "geosite-category-ads",
        "geosite-category-ads-all",
        "scepter-adblocksingbox",
      ],
      outbound: .block
    ),
    Bundle(
      name: "Private → direct",
      tags: ["geoip-private", "geosite-private"],
      outbound: .direct
    ),
  ]

  /// Tags shown in the toolbar Routing → Rule-sets checkbox menu (curated subset).
  static let menuTags: [String] = [
    "geoip-ru",
    "geosite-ru",
    "geosite-category-ru",
    "geosite-ru-available-only-inside",
    "geoip-ru-blocked",
    "geosite-ru-blocked",
    "antizapret",
    "refilter-domains",
    "refilter-ip",
    "geoip-cn",
    "geosite-cn",
    "geosite-geolocation-cn",
    "geosite-category-anticensorship",
    "geoip-ir",
    "geosite-ir",
    "geosite-category-ir",
    "geosite-category-ads",
    "geosite-category-ads-all",
    "scepter-adblocksingbox",
    "geoip-private",
    "geosite-private",
  ]

  struct Bundle: Equatable {
    var name: String
    var tags: [String]
    var outbound: OutboundSentinel

    var tagSet: Set<String> { Set(tags) }
  }

  /// Rewrite managed `[auto]` rules from currently enabled tags; keep user rules.
  static func syncing(route: RouteProfile, enabledTags: Set<String>) -> RouteProfile {
    let userRules = route.rules.filter { !$0.name.hasPrefix(managedPrefix) }
    var autoRules: [RouteRule] = []
    var covered = Set<String>()

    for bundle in bundles {
      let active = bundle.tags.filter { enabledTags.contains($0) }
      guard !active.isEmpty else { continue }
      covered.formUnion(active)
      autoRules.append(
        RouteRule(
          order: 0,
          name: managedPrefix + bundle.name,
          domain: [],
          domainSuffix: [],
          domainKeyword: [],
          ipCIDR: [],
          processName: [],
          processPath: [],
          ruleSet: active,
          outboundID: bundle.outbound.rawValue,
          invert: false
        )
      )
    }

    // Curated tags outside a bundle still get a single-tag managed rule.
    let orphanPolicyTags = Set(menuTags).subtracting(covered).intersection(enabledTags)
    for tag in menuTags where orphanPolicyTags.contains(tag) {
      autoRules.append(
        RouteRule(
          order: 0,
          name: managedPrefix + tag,
          domain: [],
          domainSuffix: [],
          domainKeyword: [],
          ipCIDR: [],
          processName: [],
          processPath: [],
          ruleSet: [tag],
          outboundID: heuristicOutbound(for: tag).rawValue,
          invert: false
        )
      )
    }

    var next = route
    next.rules = (userRules + autoRules).enumerated().map { idx, rule in
      var copy = rule
      copy.order = idx
      return copy
    }
    return next
  }

  /// Whether enabling this tag participates in auto-route wiring.
  static func isManagedTag(_ tag: String) -> Bool {
    if menuTags.contains(tag) { return true }
    return bundles.contains { $0.tagSet.contains(tag) }
  }

  static func heuristicOutbound(for tag: String) -> OutboundSentinel {
    let lower = tag.lowercased()
    if lower.contains("ads") || lower.contains("adblock") {
      return .block
    }
    if lower.contains("blocked")
      || lower.contains("gfw")
      || lower.contains("greatfire")
      || lower.contains("anticensorship")
      || lower.contains("antizapret")
      || lower.contains("refilter")
    {
      return .proxy
    }
    return .direct
  }

  /// Menu section headers + tags for checkbox dropdown.
  static let menuSections: [(title: String, tags: [String])] = [
    (
      "Russia bypass → direct",
      [
        "geoip-ru",
        "geosite-ru",
        "geosite-category-ru",
        "geosite-ru-available-only-inside",
      ]
    ),
    (
      "Russia blocked → proxy",
      ["geoip-ru-blocked", "geosite-ru-blocked", "antizapret", "refilter-domains", "refilter-ip"]
    ),
    (
      "China",
      ["geoip-cn", "geosite-cn", "geosite-geolocation-cn", "geosite-category-anticensorship"]
    ),
    ("Iran bypass → direct", ["geoip-ir", "geosite-ir", "geosite-category-ir"]),
    (
      "Ads → block",
      ["geosite-category-ads", "geosite-category-ads-all", "scepter-adblocksingbox"]
    ),
    ("Private → direct", ["geoip-private", "geosite-private"]),
  ]
}
