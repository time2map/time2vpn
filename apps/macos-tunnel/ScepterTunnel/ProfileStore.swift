import Foundation

/// Service facade over `ScepterDatabase` — keeps selection state and notifies UI.
final class ProfileStore {
  static let shared = ProfileStore()

  private let db = ScepterDatabase.shared

  private(set) var groups: [VPNGroup] = []
  private(set) var profiles: [Int: VPNProfile] = [:]
  private(set) var routeProfiles: [RouteProfile] = []
  private(set) var ruleSets: [RemoteRuleSet] = []
  var selectedGroupID: Int = 1
  var selectedProfileID: Int?
  var selectedRouteID: Int = 1

  private init() {
    reload()
  }

  func reload() {
    do {
      try db.ensureRuleSetSeed()
      groups = try db.allGroups()
      profiles = try db.allProfiles()
      routeProfiles = try db.allRouteProfiles()
      ruleSets = try db.allRuleSets()
      let settings = try db.loadSettings()
      selectedGroupID = settings.currentGroupID
      selectedProfileID = settings.currentProfileID
      selectedRouteID = settings.currentRouteID

      if groups.isEmpty {
        let g = try db.insertGroup(name: "Default")
        groups = [g]
        selectedGroupID = g.id
      }
      if !groups.contains(where: { $0.id == selectedGroupID }) {
        selectedGroupID = groups[0].id
      }
      if routeProfiles.isEmpty {
        let r = try db.upsertRouteProfile(RouteProfile(id: 0, name: "Default", defaultOutboundID: OutboundSentinel.proxy.rawValue, rules: []))
        routeProfiles = [r]
        selectedRouteID = r.id
      }
      if !routeProfiles.contains(where: { $0.id == selectedRouteID }) {
        selectedRouteID = routeProfiles[0].id
      }
      reconcileSelection()
      persistSettings()
    } catch {
      NSLog("ProfileStore reload failed: \(error)")
    }
  }

  var selectedGroup: VPNGroup? {
    groups.first { $0.id == selectedGroupID }
  }

  var selectedProfile: VPNProfile? {
    guard let id = selectedProfileID else { return nil }
    return profiles[id]
  }

  var selectedRoute: RouteProfile? {
    routeProfiles.first { $0.id == selectedRouteID }
  }

  /// Route used for the active proxy profile: bound `route_profile_id`, else app default.
  var effectiveRouteForActiveProfile: RouteProfile? {
    effectiveRoute(for: selectedProfile)
  }

  /// Resolve route for a proxy profile. `nil` binding → `settings.current_route_id`.
  func effectiveRoute(for profile: VPNProfile?) -> RouteProfile? {
    if let boundID = profile?.routeProfileID,
       let bound = routeProfiles.first(where: { $0.id == boundID })
    {
      return bound
    }
    return selectedRoute
  }

  /// Display label for a profile's routing binding (Default / route name).
  func routeBindingLabel(for profile: VPNProfile) -> String {
    guard let boundID = profile.routeProfileID else {
      return "Default (\(selectedRoute?.name ?? "—"))"
    }
    if let name = routeProfiles.first(where: { $0.id == boundID })?.name {
      return name
    }
    return "Default (\(selectedRoute?.name ?? "—"))"
  }

  /// Proxy profiles that resolve to this route (explicit bind, or unbound → app default).
  func proxyProfilesUsing(routeID: Int) -> [VPNProfile] {
    profiles.values
      .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
      .filter { profile in
        if let bound = profile.routeProfileID {
          return bound == routeID
        }
        return routeID == selectedRouteID
      }
  }

  /// Short usage blurb for Routing UI / menus (e.g. "used by profile Foo").
  func routeUsageSummary(for routeID: Int, highlighting profile: VPNProfile? = nil) -> String {
    let users = proxyProfilesUsing(routeID: routeID)
    if let profile,
       users.contains(where: { $0.id == profile.id })
    {
      return "used by profile \(profile.name)"
    }
    if users.isEmpty {
      return routeID == selectedRouteID ? "app default (no profiles)" : "not used by any profile"
    }
    if users.count == 1 {
      return "used by profile \(users[0].name)"
    }
    let listed = users.prefix(3).map(\.name).joined(separator: ", ")
    let more = users.count > 3 ? "…" : ""
    return "used by \(users.count) profiles (\(listed)\(more))"
  }

  /// Rule-sets referenced by a route's rules (route profile owns which sets it uses).
  func ruleSetsReferenced(by route: RouteProfile?) -> [RemoteRuleSet] {
    guard let route else { return enabledRuleSets }
    let tags = Set(route.rules.flatMap(\.ruleSet))
    guard !tags.isEmpty else { return [] }
    return ruleSets.filter { tags.contains($0.tag) }
  }

  var enabledRuleSets: [RemoteRuleSet] {
    ruleSets.filter(\.enabled)
  }

  func profiles(inGroup id: Int) -> [VPNProfile] {
    guard let group = groups.first(where: { $0.id == id }) else { return [] }
    return group.profileIDs.compactMap { profiles[$0] }
  }

  func selectGroup(_ id: Int) {
    selectedGroupID = id
    reconcileSelection()
    persistSettings()
  }

  func selectProfile(_ id: Int) {
    selectedProfileID = id
    persistSettings()
  }

  func selectRoute(_ id: Int) {
    selectedRouteID = id
    persistSettings()
  }

  @discardableResult
  func addGroup(name: String) throws -> VPNGroup {
    let g = try db.insertGroup(name: name)
    reload()
    selectGroup(g.id)
    return g
  }

  func renameGroup(id: Int, name: String) throws {
    try db.renameGroup(id: id, name: name)
    reload()
  }

  func deleteGroup(id: Int) throws {
    guard groups.count > 1 else {
      throw ShareLinkParser.ParseError(message: "Keep at least one group")
    }
    try db.deleteGroup(id: id)
    reload()
  }

  @discardableResult
  func saveProfile(_ profile: VPNProfile) throws -> VPNProfile {
    let saved = try db.upsertProfile(profile, appendToGroup: true)
    reload()
    selectGroup(saved.gid)
    selectProfile(saved.id)
    return saved
  }

  func deleteProfile(id: Int) throws {
    try db.deleteProfile(id: id)
    if selectedProfileID == id {
      selectedProfileID = nil
    }
    reload()
  }

  /// Update stored latency for a profile (URL test result).
  func updateLatency(profileID: Int, ms: Int?) throws {
    guard var profile = profiles[profileID] else { return }
    profile.latencyMs = ms
    _ = try db.upsertProfile(profile, appendToGroup: false)
    reload()
  }

  /// Update stored download / upload speed for a profile (Mbps; `<0` = fail).
  /// Pass `nil` for a leg to leave that column unchanged.
  func updateSpeed(profileID: Int, downloadMbps: Double?, uploadMbps: Double?) throws {
    guard var profile = profiles[profileID] else { return }
    if let downloadMbps {
      profile.speedMbps = downloadMbps
    }
    if let uploadMbps {
      profile.speedUploadMbps = uploadMbps
    }
    _ = try db.upsertProfile(profile, appendToGroup: false)
    reload()
  }

  /// Bind a proxy profile to a route, or `nil` to inherit the app default.
  /// Preserves current group/profile selection (unlike `saveProfile`).
  func setRouteBinding(profileID: Int, routeProfileID: Int?) throws {
    guard var profile = profiles[profileID] else { return }
    if profile.routeProfileID == routeProfileID { return }
    if let routeProfileID {
      guard routeProfiles.contains(where: { $0.id == routeProfileID }) else {
        throw ShareLinkParser.ParseError(message: "Route profile not found")
      }
    }
    profile.routeProfileID = routeProfileID
    _ = try db.upsertProfile(profile, appendToGroup: false)
    reload()
  }

  func importShareLinks(_ text: String) throws -> Int {
    let parsed = try ShareLinkParser.parse(text, defaultGroupID: selectedGroupID)
    for p in parsed {
      _ = try db.upsertProfile(p, appendToGroup: true)
    }
    reload()
    if let last = parsed.last {
      // After reload, pick the newest profile with matching name+server in group.
      let list = profiles(inGroup: selectedGroupID)
      if let match = list.last(where: { $0.name == last.name && $0.outbound.server == last.outbound.server }) {
        selectProfile(match.id)
      }
    }
    return parsed.count
  }

  /// Persists a route profile. Does **not** change the app-wide default
  /// (`settings.current_route_id`); use `selectRoute` / “Use as Default” for that.
  @discardableResult
  func saveRouteProfile(_ profile: RouteProfile) throws -> RouteProfile {
    let saved = try db.upsertRouteProfile(profile)
    reload()
    return saved
  }

  func deleteRouteProfile(id: Int) throws {
    guard routeProfiles.count > 1 else {
      throw ShareLinkParser.ParseError(message: "Keep at least one route profile")
    }
    try db.deleteRouteProfile(id: id)
    reload()
  }

  // MARK: - Rule sets

  @discardableResult
  func saveRuleSet(_ item: RemoteRuleSet) throws -> RemoteRuleSet {
    let saved = try db.upsertRuleSet(item)
    reload()
    return saved
  }

  func deleteRuleSet(id: Int) throws {
    if let existing = ruleSets.first(where: { $0.id == id }) {
      let url = existing.localFileURL()
      try? FileManager.default.removeItem(at: url)
    }
    try db.deleteRuleSet(id: id)
    reload()
  }

  /// Enable/disable a rule-set and sync Throne-style `[auto]` route rules.
  /// - Parameter syncOntoRouteID: route profile id to rewrite. When `nil`, uses the
  ///   route bound to the selected proxy profile (or app default if unbound).
  ///   Routing UI must pass the **editing** route id — never omit it and rely on
  ///   `settings.current_route_id` unless that id is the one being edited.
  /// - Returns: whether managed route rules changed, and the route that received them.
  ///
  /// Important: `[auto]` tags are **per-route**. Enabling a set adds that tag to the
  /// target route’s managed rules (keeping tags already on that route). It does **not**
  /// rebuild the target from every globally enabled rule-set — that would copy Strict /
  /// Default wiring onto ExceptRU (and heal would pollute Default the other way).
  @discardableResult
  func setRuleSetEnabled(
    id: Int,
    enabled: Bool,
    syncOntoRouteID: Int? = nil
  ) throws -> (rulesChanged: Bool, targetRoute: RouteProfile?) {
    guard var item = ruleSets.first(where: { $0.id == id }) else {
      throw ShareLinkParser.ParseError(message: "Rule-set not found")
    }
    item.enabled = enabled
    _ = try db.upsertRuleSet(item)
    reload()
    let target: RouteProfile?
    if let syncOntoRouteID {
      target = routeProfiles.first { $0.id == syncOntoRouteID }
      if target == nil {
        throw ShareLinkParser.ParseError(
          message: "Route profile id \(syncOntoRouteID) not found for rule-set sync"
        )
      }
    } else {
      target = effectiveRouteForActiveProfile ?? selectedRoute
    }
    let changed = try syncAutoRouteRules(on: target, togglingTag: item.tag, enabled: enabled)
    let fresh = target.flatMap { t in routeProfiles.first { $0.id == t.id } } ?? target
    return (changed, fresh)
  }

  /// Convenience for callers that still hold a `RouteProfile` value (matched by id).
  @discardableResult
  func setRuleSetEnabled(id: Int, enabled: Bool, syncOnto route: RouteProfile?) throws -> Bool {
    let result = try setRuleSetEnabled(id: id, enabled: enabled, syncOntoRouteID: route?.id)
    return result.rulesChanged
  }

  /// Rebuild managed `[auto]` rules on the app-default route from that route’s own tags.
  @discardableResult
  func syncAutoRouteRules() throws -> Bool {
    try syncAutoRouteRules(on: selectedRoute)
  }

  /// Rebuild managed `[auto]` rules on a specific route from tags already on that route.
  @discardableResult
  func syncAutoRouteRules(on route: RouteProfile?) throws -> Bool {
    try syncAutoRouteRules(on: route, togglingTag: nil, enabled: nil)
  }

  /// - Parameters:
  ///   - togglingTag: when set, add (`enabled == true`) or remove (`enabled == false`)
  ///     this tag from the route’s managed set before rewriting `[auto]` rules.
  @discardableResult
  func syncAutoRouteRules(
    on route: RouteProfile?,
    togglingTag: String?,
    enabled: Bool?
  ) throws -> Bool {
    guard let route else { return false }
    let globallyEnabled = Set(ruleSets.filter(\.enabled).map(\.tag))
    var tags = Set(
      route.rules
        .filter { $0.name.hasPrefix(RuleSetAutoRoute.managedPrefix) }
        .flatMap(\.ruleSet)
    )
    if let togglingTag, let enabled {
      if enabled {
        tags.insert(togglingTag)
      } else {
        tags.remove(togglingTag)
      }
    }
    // Only keep tags that are still enabled globally (download/cache on).
    tags = tags.intersection(globallyEnabled)
    if enabled == true, let togglingTag {
      tags.insert(togglingTag)
    }
    // Complete bundles this route already participates in (enabled siblings only).
    for bundle in RuleSetAutoRoute.bundles where !bundle.tagSet.isDisjoint(with: tags) {
      tags.formUnion(bundle.tagSet.intersection(globallyEnabled))
    }
    let next = RuleSetAutoRoute.syncing(route: route, enabledTags: tags)
    guard next.rules != route.rules else { return false }
    let saved = try db.upsertRouteProfile(next)
    if let idx = routeProfiles.firstIndex(where: { $0.id == saved.id }) {
      routeProfiles[idx] = saved
    } else {
      reload()
    }
    return true
  }

  /// Older DBs / incomplete bundles: refresh `[auto]` rules on routes that already have them.
  /// Never force-wires all globally enabled tags onto app Default — that polluted
  /// Strict-proxy whenever the user enabled sets for another route then Started VPN.
  @discardableResult
  func healMissingAutoRouteRulesIfNeeded() throws -> Bool {
    try healMissingAutoRouteRulesIfNeeded(on: effectiveRouteForActiveProfile)
  }

  @discardableResult
  func healMissingAutoRouteRulesIfNeeded(on route: RouteProfile?) throws -> Bool {
    guard let route else { return false }
    let hasAuto = route.rules.contains { $0.name.hasPrefix(RuleSetAutoRoute.managedPrefix) }
    guard hasAuto else { return false }
    return try syncAutoRouteRules(on: route)
  }

  /// Download one rule-set into the App Group `rule-sets/` cache.
  func downloadRuleSet(
    id: Int,
    log: @escaping (String) -> Void,
    completion: @escaping (Result<RemoteRuleSet, Error>) -> Void
  ) {
    guard var item = ruleSets.first(where: { $0.id == id }) else {
      completion(.failure(ShareLinkParser.ParseError(message: "Rule-set not found")))
      return
    }
    let dest = item.localFileURL()
    let mirrored = RuleSetDefaults.mirroredURL(item.url)
    log("Downloading rule-set \(item.tag)…")
    log("  URL: \(mirrored)")
    Task {
      do {
        try await RuleSetDownloader.download(urlString: item.url, to: dest, useMirror: true)
        let size = (try? FileManager.default.attributesOfItem(atPath: dest.path)[.size] as? NSNumber)?.int64Value ?? 0
        item.localFilename = dest.lastPathComponent
        item.lastDownloadedAt = Int(Date().timeIntervalSince1970)
        item.lastError = ""
        let saved = try db.upsertRuleSet(item)
        await MainActor.run {
          self.reload()
          log("Downloaded \(saved.tag) (\(size) bytes) → \(dest.path)")
          completion(.success(saved))
        }
      } catch {
        item.lastError = error.localizedDescription
        _ = try? db.upsertRuleSet(item)
        await MainActor.run {
          self.reload()
          log("Rule-set \(item.tag) download failed: \(error.localizedDescription)")
          completion(.failure(error))
        }
      }
    }
  }

  /// Refresh all enabled rule-sets sequentially.
  func downloadEnabledRuleSets(
    log: @escaping (String) -> Void,
    completion: @escaping () -> Void
  ) {
    let targets = enabledRuleSets
    guard !targets.isEmpty else {
      log("No enabled rule-sets to download.")
      completion()
      return
    }
    log("Refreshing \(targets.count) enabled rule-set(s)…")
    downloadRuleSetsSequentially(ids: targets.map(\.id), index: 0, log: log, completion: completion)
  }

  private func downloadRuleSetsSequentially(
    ids: [Int],
    index: Int,
    log: @escaping (String) -> Void,
    completion: @escaping () -> Void
  ) {
    guard index < ids.count else {
      completion()
      return
    }
    downloadRuleSet(id: ids[index], log: log) { [weak self] _ in
      self?.downloadRuleSetsSequentially(ids: ids, index: index + 1, log: log, completion: completion)
    }
  }

  /// Build + write sing-box JSON for the current selection; returns JSON text.
  /// Uses the active profile's bound route (or app default) and only includes
  /// rule-sets referenced by that route's rules.
  func exportActiveConfig() throws -> String {
    guard let profile = selectedProfile else {
      throw ShareLinkParser.ParseError(message: "No profile selected")
    }
    let route = effectiveRoute(for: profile)
    _ = try healMissingAutoRouteRulesIfNeeded(on: route)
    // Re-resolve after possible heal rewrite.
    let healedRoute = effectiveRoute(for: profile)
    let json = try SingBoxConfigBuilder.build(.init(
      profile: profile,
      route: healedRoute,
      ruleSets: ruleSetsReferenced(by: healedRoute),
      allProfiles: profiles
    ))
    try SingBoxConfigBuilder.writeActiveConfig(json)
    return json
  }

  private func reconcileSelection() {
    let list = profiles(inGroup: selectedGroupID)
    if let current = selectedProfileID, list.contains(where: { $0.id == current }) {
      return
    }
    selectedProfileID = list.first?.id
  }

  private func persistSettings() {
    do {
      try db.saveSettings(AppSettings(
        currentGroupID: selectedGroupID,
        currentProfileID: selectedProfileID,
        currentRouteID: selectedRouteID
      ))
    } catch {
      NSLog("ProfileStore persistSettings failed: \(error)")
    }
  }
}
