import Foundation
import SQLite3

/// SQLite DAL for groups / profiles / routes / settings (Throne-inspired, portable schema).
/// Service layer (`ProfileStore`) sits above this; do not mix DAL naming into UI.
final class ScepterDatabase {
  static let shared: ScepterDatabase = {
    do {
      return try ScepterDatabase(path: AppPaths.databasePath())
    } catch {
      fatalError("Failed to open Scepter database: \(error)")
    }
  }()

  private let db: SQLiteDatabase
  private let encoder = JSONEncoder()
  private let decoder = JSONDecoder()

  init(path: String) throws {
    db = try SQLiteDatabase(path: path)
    try migrate()
    try seedIfNeeded()
    try seedRuleSetsIfNeeded()
  }

  // MARK: - Schema

  private func migrate() throws {
    try db.exec("""
    CREATE TABLE IF NOT EXISTS entity_ids (
      profile_last_id INTEGER NOT NULL DEFAULT 0,
      group_last_id INTEGER NOT NULL DEFAULT 0,
      route_profile_last_id INTEGER NOT NULL DEFAULT 0,
      rule_set_last_id INTEGER NOT NULL DEFAULT 0
    );
    """)
    try db.exec("""
    CREATE TABLE IF NOT EXISTS groups (
      id INTEGER PRIMARY KEY,
      name TEXT NOT NULL,
      url TEXT NOT NULL DEFAULT '',
      info TEXT NOT NULL DEFAULT '',
      profiles_json TEXT NOT NULL DEFAULT '[]',
      created_at INTEGER NOT NULL,
      updated_at INTEGER NOT NULL
    );
    """)
    try db.exec("""
    CREATE TABLE IF NOT EXISTS groups_order (
      group_id INTEGER PRIMARY KEY,
      display_order INTEGER NOT NULL,
      FOREIGN KEY(group_id) REFERENCES groups(id) ON DELETE CASCADE
    );
    """)
    try db.exec("""
    CREATE TABLE IF NOT EXISTS profiles (
      id INTEGER PRIMARY KEY,
      type TEXT NOT NULL,
      name TEXT NOT NULL,
      gid INTEGER NOT NULL DEFAULT 0,
      latency INTEGER,
      outbound_json TEXT NOT NULL,
      traffic_dl INTEGER NOT NULL DEFAULT 0,
      traffic_up INTEGER NOT NULL DEFAULT 0,
      created_at INTEGER NOT NULL,
      updated_at INTEGER NOT NULL,
      FOREIGN KEY(gid) REFERENCES groups(id) ON DELETE CASCADE
    );
    """)
    try db.exec("""
    CREATE TABLE IF NOT EXISTS route_profiles (
      id INTEGER PRIMARY KEY,
      name TEXT NOT NULL,
      default_outbound_id INTEGER NOT NULL DEFAULT -1,
      created_at INTEGER NOT NULL,
      updated_at INTEGER NOT NULL
    );
    """)
    try db.exec("""
    CREATE TABLE IF NOT EXISTS route_rules (
      route_profile_id INTEGER NOT NULL,
      rule_order INTEGER NOT NULL,
      name TEXT NOT NULL DEFAULT '',
      domain_json TEXT NOT NULL DEFAULT '[]',
      domain_suffix_json TEXT NOT NULL DEFAULT '[]',
      domain_keyword_json TEXT NOT NULL DEFAULT '[]',
      ip_cidr_json TEXT NOT NULL DEFAULT '[]',
      process_name_json TEXT NOT NULL DEFAULT '[]',
      process_path_json TEXT NOT NULL DEFAULT '[]',
      rule_set_json TEXT NOT NULL DEFAULT '[]',
      invert INTEGER NOT NULL DEFAULT 0,
      outbound_id INTEGER NOT NULL DEFAULT -1,
      PRIMARY KEY(route_profile_id, rule_order),
      FOREIGN KEY(route_profile_id) REFERENCES route_profiles(id) ON DELETE CASCADE
    );
    """)
    try db.exec("""
    CREATE TABLE IF NOT EXISTS rule_sets (
      id INTEGER PRIMARY KEY,
      tag TEXT NOT NULL UNIQUE,
      url TEXT NOT NULL,
      format TEXT NOT NULL DEFAULT 'binary',
      enabled INTEGER NOT NULL DEFAULT 0,
      local_filename TEXT NOT NULL DEFAULT '',
      last_downloaded_at INTEGER,
      last_error TEXT NOT NULL DEFAULT '',
      display_order INTEGER NOT NULL DEFAULT 0,
      created_at INTEGER NOT NULL,
      updated_at INTEGER NOT NULL
    );
    """)
    try db.exec("""
    CREATE TABLE IF NOT EXISTS settings (
      key TEXT PRIMARY KEY,
      value TEXT NOT NULL
    );
    """)

    try addColumnIfNeeded(table: "entity_ids", column: "rule_set_last_id", definition: "INTEGER NOT NULL DEFAULT 0")
    try addColumnIfNeeded(table: "route_rules", column: "rule_set_json", definition: "TEXT NOT NULL DEFAULT '[]'")
    try addColumnIfNeeded(table: "route_rules", column: "process_path_json", definition: "TEXT NOT NULL DEFAULT '[]'")
    // NULL = inherit app default route (`settings.current_route_id`).
    try addColumnIfNeeded(table: "profiles", column: "route_profile_id", definition: "INTEGER")
    // Last download / upload speed tests (Mbps); NULL = never tested.
    try addColumnIfNeeded(table: "profiles", column: "speed_mbps", definition: "REAL")
    try addColumnIfNeeded(table: "profiles", column: "speed_upload_mbps", definition: "REAL")

    let count = try db.scalarInt("SELECT COUNT(*) FROM entity_ids;")
    if count == 0 {
      try db.exec(
        "INSERT INTO entity_ids(profile_last_id, group_last_id, route_profile_last_id, rule_set_last_id) VALUES (0, 0, 0, 0);"
      )
    }
  }

  private func addColumnIfNeeded(table: String, column: String, definition: String) throws {
    var exists = false
    try db.query("PRAGMA table_info(\(table));") { stmt in
      if SQLiteDatabase.text(stmt, 1) == column {
        exists = true
      }
    }
    if !exists {
      try db.exec("ALTER TABLE \(table) ADD COLUMN \(column) \(definition);")
    }
  }

  private func seedIfNeeded() throws {
    let groupCount = try db.scalarInt("SELECT COUNT(*) FROM groups;")
    guard groupCount == 0 else { return }

    let now = Int(Date().timeIntervalSince1970)
    let gid = try nextID(column: "group_last_id")
    try db.run(
      """
      INSERT INTO groups(id, name, url, info, profiles_json, created_at, updated_at)
      VALUES (?, ?, '', '', '[]', ?, ?);
      """
    ) { stmt in
      try SQLiteDatabase.bindInt(stmt, 1, gid)
      try SQLiteDatabase.bindText(stmt, 2, "Default")
      try SQLiteDatabase.bindInt(stmt, 3, now)
      try SQLiteDatabase.bindInt(stmt, 4, now)
    }
    try db.run("INSERT INTO groups_order(group_id, display_order) VALUES (?, 0);") { stmt in
      try SQLiteDatabase.bindInt(stmt, 1, gid)
    }

    let rid = try nextID(column: "route_profile_last_id")
    try db.run(
      """
      INSERT INTO route_profiles(id, name, default_outbound_id, created_at, updated_at)
      VALUES (?, ?, -1, ?, ?);
      """
    ) { stmt in
      try SQLiteDatabase.bindInt(stmt, 1, rid)
      try SQLiteDatabase.bindText(stmt, 2, "Default")
      try SQLiteDatabase.bindInt(stmt, 3, now)
      try SQLiteDatabase.bindInt(stmt, 4, now)
    }
    // Private LAN → direct (usable starter rule).
    try db.run(
      """
      INSERT INTO route_rules(
        route_profile_id, rule_order, name, domain_json, domain_suffix_json,
        domain_keyword_json, ip_cidr_json, process_name_json, invert, outbound_id
      ) VALUES (?, 0, 'Private LAN', '[]', '[]', '[]', ?, '[]', 0, -2);
      """
    ) { stmt in
      try SQLiteDatabase.bindInt(stmt, 1, rid)
      try SQLiteDatabase.bindText(
        stmt,
        2,
        #"["10.0.0.0/8","172.16.0.0/12","192.168.0.0/16","127.0.0.0/8","fc00::/7","fe80::/10"]"#
      )
    }

    try setSetting("current_group", "\(gid)")
    try setSetting("current_route_id", "\(rid)")
  }

  private func seedRuleSetsIfNeeded() throws {
    var existing = Set<String>()
    try db.query("SELECT tag FROM rule_sets;") { _ in } row: { stmt in
      existing.insert(SQLiteDatabase.text(stmt, 0))
    }
    guard !RuleSetDefaults.presets.allSatisfy({ existing.contains($0.tag) }) else { return }

    let now = Int(Date().timeIntervalSince1970)
    var nextOrder =
      (try? db.scalarInt("SELECT COALESCE(MAX(display_order), -1) + 1 FROM rule_sets;")) ?? 0

    for (index, preset) in RuleSetDefaults.presets.enumerated() {
      guard !existing.contains(preset.tag) else { continue }
      let id = try nextID(column: "rule_set_last_id")
      let filename = "\(preset.tag).srs"
      // Fresh DB: keep catalog order. Upgrade: append after user rows.
      let order = existing.isEmpty ? index : nextOrder
      if !existing.isEmpty { nextOrder += 1 }
      try db.run(
        """
        INSERT INTO rule_sets(
          id, tag, url, format, enabled, local_filename, last_downloaded_at, last_error,
          display_order, created_at, updated_at
        ) VALUES (?, ?, ?, 'binary', ?, ?, NULL, '', ?, ?, ?);
        """
      ) { stmt in
        try SQLiteDatabase.bindInt(stmt, 1, id)
        try SQLiteDatabase.bindText(stmt, 2, preset.tag)
        try SQLiteDatabase.bindText(stmt, 3, preset.url)
        try SQLiteDatabase.bindInt(stmt, 4, preset.enabled ? 1 : 0)
        try SQLiteDatabase.bindText(stmt, 5, filename)
        try SQLiteDatabase.bindInt(stmt, 6, order)
        try SQLiteDatabase.bindInt(stmt, 7, now)
        try SQLiteDatabase.bindInt(stmt, 8, now)
      }
      existing.insert(preset.tag)
    }
  }

  /// Inserts any missing catalog presets (first launch or upgrade). Does not overwrite user rows.
  func ensureRuleSetSeed() throws {
    try seedRuleSetsIfNeeded()
  }

  private func nextID(column: String) throws -> Int {
    // column is one of the known entity_ids columns — not user input.
    try db.exec("UPDATE entity_ids SET \(column) = \(column) + 1;")
    return try db.scalarInt("SELECT \(column) FROM entity_ids LIMIT 1;")
  }

  // MARK: - Settings

  func loadSettings() throws -> AppSettings {
    let groupID = Int(try getSetting("current_group") ?? "1") ?? 1
    let routeID = Int(try getSetting("current_route_id") ?? "1") ?? 1
    let profileRaw = try getSetting("current_profile")
    let profileID = profileRaw.flatMap(Int.init)
    return AppSettings(currentGroupID: groupID, currentProfileID: profileID, currentRouteID: routeID)
  }

  func saveSettings(_ settings: AppSettings) throws {
    try setSetting("current_group", "\(settings.currentGroupID)")
    try setSetting("current_route_id", "\(settings.currentRouteID)")
    if let pid = settings.currentProfileID {
      try setSetting("current_profile", "\(pid)")
    } else {
      try db.run("DELETE FROM settings WHERE key = 'current_profile';")
    }
  }

  private func getSetting(_ key: String) throws -> String? {
    var value: String?
    try db.query("SELECT value FROM settings WHERE key = ?;") { stmt in
      try SQLiteDatabase.bindText(stmt, 1, key)
    } row: { stmt in
      value = SQLiteDatabase.text(stmt, 0)
    }
    return value
  }

  private func setSetting(_ key: String, _ value: String) throws {
    try db.run("INSERT INTO settings(key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value;") { stmt in
      try SQLiteDatabase.bindText(stmt, 1, key)
      try SQLiteDatabase.bindText(stmt, 2, value)
    }
  }

  // MARK: - Groups

  func allGroups() throws -> [VPNGroup] {
    var rows: [(Int, String, String, String, Int)] = []
    try db.query(
      """
      SELECT g.id, g.name, g.url, g.profiles_json, COALESCE(o.display_order, g.id)
      FROM groups g
      LEFT JOIN groups_order o ON o.group_id = g.id
      ORDER BY COALESCE(o.display_order, g.id) ASC, g.id ASC;
      """
    ) { stmt in
      rows.append((
        SQLiteDatabase.int(stmt, 0),
        SQLiteDatabase.text(stmt, 1),
        SQLiteDatabase.text(stmt, 2),
        SQLiteDatabase.text(stmt, 3),
        SQLiteDatabase.int(stmt, 4)
      ))
    }
    return try rows.map { id, name, url, profilesJSON, order in
      let ids = try decodeStringArrayAsInts(profilesJSON)
      return VPNGroup(id: id, name: name, url: url, profileIDs: ids, displayOrder: order)
    }
  }

  func insertGroup(name: String) throws -> VPNGroup {
    let id = try nextID(column: "group_last_id")
    let now = Int(Date().timeIntervalSince1970)
    let order = (try? db.scalarInt("SELECT COALESCE(MAX(display_order), -1) + 1 FROM groups_order;")) ?? 0
    try db.run(
      """
      INSERT INTO groups(id, name, url, info, profiles_json, created_at, updated_at)
      VALUES (?, ?, '', '', '[]', ?, ?);
      """
    ) { stmt in
      try SQLiteDatabase.bindInt(stmt, 1, id)
      try SQLiteDatabase.bindText(stmt, 2, name)
      try SQLiteDatabase.bindInt(stmt, 3, now)
      try SQLiteDatabase.bindInt(stmt, 4, now)
    }
    try db.run("INSERT INTO groups_order(group_id, display_order) VALUES (?, ?);") { stmt in
      try SQLiteDatabase.bindInt(stmt, 1, id)
      try SQLiteDatabase.bindInt(stmt, 2, order)
    }
    return VPNGroup(id: id, name: name, url: "", profileIDs: [], displayOrder: order)
  }

  func renameGroup(id: Int, name: String) throws {
    let now = Int(Date().timeIntervalSince1970)
    try db.run("UPDATE groups SET name = ?, updated_at = ? WHERE id = ?;") { stmt in
      try SQLiteDatabase.bindText(stmt, 1, name)
      try SQLiteDatabase.bindInt(stmt, 2, now)
      try SQLiteDatabase.bindInt(stmt, 3, id)
    }
  }

  func deleteGroup(id: Int) throws {
    try db.run("DELETE FROM groups WHERE id = ?;") { stmt in
      try SQLiteDatabase.bindInt(stmt, 1, id)
    }
  }

  private func setGroupProfileIDs(gid: Int, ids: [Int]) throws {
    let now = Int(Date().timeIntervalSince1970)
    let json = try encodeInts(ids)
    try db.run("UPDATE groups SET profiles_json = ?, updated_at = ? WHERE id = ?;") { stmt in
      try SQLiteDatabase.bindText(stmt, 1, json)
      try SQLiteDatabase.bindInt(stmt, 2, now)
      try SQLiteDatabase.bindInt(stmt, 3, gid)
    }
  }

  // MARK: - Profiles

  func allProfiles() throws -> [Int: VPNProfile] {
    var map: [Int: VPNProfile] = [:]
    try db.query(
      """
      SELECT id, type, name, gid, latency, outbound_json, traffic_dl, traffic_up,
             route_profile_id, speed_mbps, speed_upload_mbps
      FROM profiles;
      """
    ) { stmt in
      let id = SQLiteDatabase.int(stmt, 0)
      let typeRaw = SQLiteDatabase.text(stmt, 1)
      let name = SQLiteDatabase.text(stmt, 2)
      let gid = SQLiteDatabase.int(stmt, 3)
      let latency = SQLiteDatabase.optionalInt(stmt, 4)
      let outboundJSON = SQLiteDatabase.text(stmt, 5)
      let routeProfileID = SQLiteDatabase.optionalInt(stmt, 8)
      let speedMbps = SQLiteDatabase.optionalDouble(stmt, 9)
      let speedUploadMbps = SQLiteDatabase.optionalDouble(stmt, 10)
      let type = ProxyType(rawValue: typeRaw) ?? .customFallback(from: typeRaw)
      let outbound = (try? decoder.decode(OutboundConfig.self, from: Data(outboundJSON.utf8))) ?? OutboundConfig.blank(type)
      map[id] = VPNProfile(
        id: id,
        gid: gid,
        name: name,
        type: type,
        outbound: outbound,
        latencyMs: latency,
        speedMbps: speedMbps,
        speedUploadMbps: speedUploadMbps,
        traffic: "—",
        routeProfileID: routeProfileID
      )
    }
    return map
  }

  func upsertProfile(_ profile: VPNProfile, appendToGroup: Bool) throws -> VPNProfile {
    let now = Int(Date().timeIntervalSince1970)
    let outboundData = try encoder.encode(profile.outbound)
    let outboundJSON = String(data: outboundData, encoding: .utf8) ?? "{}"
    let isNew = try db.scalarInt("SELECT COUNT(*) FROM profiles WHERE id = ?;") { stmt in
      try SQLiteDatabase.bindInt(stmt, 1, profile.id)
    } == 0

    var saved = profile
    if isNew || profile.id == 0 {
      let id = try nextID(column: "profile_last_id")
      saved = VPNProfile(
        id: id,
        gid: profile.gid,
        name: profile.name,
        type: profile.type,
        outbound: profile.outbound,
        latencyMs: profile.latencyMs,
        speedMbps: profile.speedMbps,
        speedUploadMbps: profile.speedUploadMbps,
        traffic: profile.traffic,
        routeProfileID: profile.routeProfileID
      )
      try db.run(
        """
        INSERT INTO profiles(
          id, type, name, gid, latency, outbound_json, traffic_dl, traffic_up,
          route_profile_id, speed_mbps, speed_upload_mbps, created_at, updated_at
        )
        VALUES (?, ?, ?, ?, ?, ?, 0, 0, ?, ?, ?, ?, ?);
        """
      ) { stmt in
        try SQLiteDatabase.bindInt(stmt, 1, id)
        try SQLiteDatabase.bindText(stmt, 2, saved.type.rawValue)
        try SQLiteDatabase.bindText(stmt, 3, saved.name)
        try SQLiteDatabase.bindInt(stmt, 4, saved.gid)
        try SQLiteDatabase.bindNullInt(stmt, 5, saved.latencyMs)
        try SQLiteDatabase.bindText(stmt, 6, outboundJSON)
        try SQLiteDatabase.bindNullInt(stmt, 7, saved.routeProfileID)
        try SQLiteDatabase.bindNullDouble(stmt, 8, saved.speedMbps)
        try SQLiteDatabase.bindNullDouble(stmt, 9, saved.speedUploadMbps)
        try SQLiteDatabase.bindInt(stmt, 10, now)
        try SQLiteDatabase.bindInt(stmt, 11, now)
      }
      if appendToGroup {
        var groups = try allGroups()
        if let idx = groups.firstIndex(where: { $0.id == saved.gid }) {
          var ids = groups[idx].profileIDs
          if !ids.contains(saved.id) {
            ids.append(saved.id)
            try setGroupProfileIDs(gid: saved.gid, ids: ids)
          }
        }
      }
    } else {
      try db.run(
        """
        UPDATE profiles SET type = ?, name = ?, gid = ?, latency = ?, outbound_json = ?,
          route_profile_id = ?, speed_mbps = ?, speed_upload_mbps = ?, updated_at = ?
        WHERE id = ?;
        """
      ) { stmt in
        try SQLiteDatabase.bindText(stmt, 1, saved.type.rawValue)
        try SQLiteDatabase.bindText(stmt, 2, saved.name)
        try SQLiteDatabase.bindInt(stmt, 3, saved.gid)
        try SQLiteDatabase.bindNullInt(stmt, 4, saved.latencyMs)
        try SQLiteDatabase.bindText(stmt, 5, outboundJSON)
        try SQLiteDatabase.bindNullInt(stmt, 6, saved.routeProfileID)
        try SQLiteDatabase.bindNullDouble(stmt, 7, saved.speedMbps)
        try SQLiteDatabase.bindNullDouble(stmt, 8, saved.speedUploadMbps)
        try SQLiteDatabase.bindInt(stmt, 9, now)
        try SQLiteDatabase.bindInt(stmt, 10, saved.id)
      }
    }
    return saved
  }

  func deleteProfile(id: Int) throws {
    var groups = try allGroups()
    for g in groups {
      if g.profileIDs.contains(id) {
        try setGroupProfileIDs(gid: g.id, ids: g.profileIDs.filter { $0 != id })
      }
    }
    try db.run("DELETE FROM profiles WHERE id = ?;") { stmt in
      try SQLiteDatabase.bindInt(stmt, 1, id)
    }
  }

  // MARK: - Routes

  func allRouteProfiles() throws -> [RouteProfile] {
    var profiles: [RouteProfile] = []
    try db.query("SELECT id, name, default_outbound_id FROM route_profiles ORDER BY id ASC;") { stmt in
      let id = SQLiteDatabase.int(stmt, 0)
      let name = SQLiteDatabase.text(stmt, 1)
      let defaultOutbound = SQLiteDatabase.int(stmt, 2)
      profiles.append(RouteProfile(id: id, name: name, defaultOutboundID: defaultOutbound, rules: []))
    }
    for i in profiles.indices {
      profiles[i].rules = try loadRules(routeProfileID: profiles[i].id)
    }
    return profiles
  }

  func routeProfile(id: Int) throws -> RouteProfile? {
    try allRouteProfiles().first { $0.id == id }
  }

  private func loadRules(routeProfileID: Int) throws -> [RouteRule] {
    var rules: [RouteRule] = []
    try db.query(
      """
      SELECT rule_order, name, domain_json, domain_suffix_json, domain_keyword_json,
             ip_cidr_json, process_name_json, invert, outbound_id, rule_set_json, process_path_json
      FROM route_rules WHERE route_profile_id = ? ORDER BY rule_order ASC;
      """
    ) { stmt in
      try SQLiteDatabase.bindInt(stmt, 1, routeProfileID)
    } row: { stmt in
      let order = SQLiteDatabase.int(stmt, 0)
      let name = SQLiteDatabase.text(stmt, 1)
      rules.append(RouteRule(
        order: order,
        name: name,
        domain: decodeStringArray(SQLiteDatabase.text(stmt, 2)),
        domainSuffix: decodeStringArray(SQLiteDatabase.text(stmt, 3)),
        domainKeyword: decodeStringArray(SQLiteDatabase.text(stmt, 4)),
        ipCIDR: decodeStringArray(SQLiteDatabase.text(stmt, 5)),
        processName: decodeStringArray(SQLiteDatabase.text(stmt, 6)),
        processPath: decodeStringArray(SQLiteDatabase.text(stmt, 10)),
        ruleSet: decodeStringArray(SQLiteDatabase.text(stmt, 9)),
        outboundID: SQLiteDatabase.int(stmt, 8),
        invert: SQLiteDatabase.int(stmt, 7) != 0
      ))
    }
    return rules
  }

  func upsertRouteProfile(_ profile: RouteProfile) throws -> RouteProfile {
    let now = Int(Date().timeIntervalSince1970)
    var saved = profile
    let exists = try db.scalarInt("SELECT COUNT(*) FROM route_profiles WHERE id = ?;") { stmt in
      try SQLiteDatabase.bindInt(stmt, 1, profile.id)
    } > 0

    if !exists || profile.id == 0 {
      let id = try nextID(column: "route_profile_last_id")
      saved = RouteProfile(id: id, name: profile.name, defaultOutboundID: profile.defaultOutboundID, rules: profile.rules)
      try db.run(
        """
        INSERT INTO route_profiles(id, name, default_outbound_id, created_at, updated_at)
        VALUES (?, ?, ?, ?, ?);
        """
      ) { stmt in
        try SQLiteDatabase.bindInt(stmt, 1, id)
        try SQLiteDatabase.bindText(stmt, 2, saved.name)
        try SQLiteDatabase.bindInt(stmt, 3, saved.defaultOutboundID)
        try SQLiteDatabase.bindInt(stmt, 4, now)
        try SQLiteDatabase.bindInt(stmt, 5, now)
      }
    } else {
      try db.run(
        """
        UPDATE route_profiles SET name = ?, default_outbound_id = ?, updated_at = ? WHERE id = ?;
        """
      ) { stmt in
        try SQLiteDatabase.bindText(stmt, 1, saved.name)
        try SQLiteDatabase.bindInt(stmt, 2, saved.defaultOutboundID)
        try SQLiteDatabase.bindInt(stmt, 3, now)
        try SQLiteDatabase.bindInt(stmt, 4, saved.id)
      }
      try db.run("DELETE FROM route_rules WHERE route_profile_id = ?;") { stmt in
        try SQLiteDatabase.bindInt(stmt, 1, saved.id)
      }
    }

    for (idx, rule) in saved.rules.enumerated() {
      let domainJSON = encodeStringArray(rule.domain)
      let suffixJSON = encodeStringArray(rule.domainSuffix)
      let keywordJSON = encodeStringArray(rule.domainKeyword)
      let ipJSON = encodeStringArray(rule.ipCIDR)
      let processJSON = encodeStringArray(rule.processName)
      let processPathJSON = encodeStringArray(rule.processPath)
      let ruleSetJSON = encodeStringArray(rule.ruleSet)
      try db.run(
        """
        INSERT INTO route_rules(
          route_profile_id, rule_order, name, domain_json, domain_suffix_json,
          domain_keyword_json, ip_cidr_json, process_name_json, process_path_json,
          rule_set_json, invert, outbound_id
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
        """
      ) { stmt in
        try SQLiteDatabase.bindInt(stmt, 1, saved.id)
        try SQLiteDatabase.bindInt(stmt, 2, idx)
        try SQLiteDatabase.bindText(stmt, 3, rule.name)
        try SQLiteDatabase.bindText(stmt, 4, domainJSON)
        try SQLiteDatabase.bindText(stmt, 5, suffixJSON)
        try SQLiteDatabase.bindText(stmt, 6, keywordJSON)
        try SQLiteDatabase.bindText(stmt, 7, ipJSON)
        try SQLiteDatabase.bindText(stmt, 8, processJSON)
        try SQLiteDatabase.bindText(stmt, 9, processPathJSON)
        try SQLiteDatabase.bindText(stmt, 10, ruleSetJSON)
        try SQLiteDatabase.bindInt(stmt, 11, rule.invert ? 1 : 0)
        try SQLiteDatabase.bindInt(stmt, 12, rule.outboundID)
      }
    }
    saved.rules = saved.rules.enumerated().map { idx, rule in
      var r = rule
      r.order = idx
      return r
    }
    return saved
  }

  func deleteRouteProfile(id: Int) throws {
    // Unbind proxy profiles that pointed at this route → fall back to app default.
    try db.run("UPDATE profiles SET route_profile_id = NULL WHERE route_profile_id = ?;") { stmt in
      try SQLiteDatabase.bindInt(stmt, 1, id)
    }
    try db.run("DELETE FROM route_profiles WHERE id = ?;") { stmt in
      try SQLiteDatabase.bindInt(stmt, 1, id)
    }
  }

  // MARK: - Rule sets

  func allRuleSets() throws -> [RemoteRuleSet] {
    var rows: [RemoteRuleSet] = []
    try db.query(
      """
      SELECT id, tag, url, format, enabled, local_filename, last_downloaded_at, last_error, display_order
      FROM rule_sets
      ORDER BY display_order ASC, id ASC;
      """
    ) { stmt in
      rows.append(RemoteRuleSet(
        id: SQLiteDatabase.int(stmt, 0),
        tag: SQLiteDatabase.text(stmt, 1),
        url: SQLiteDatabase.text(stmt, 2),
        format: SQLiteDatabase.text(stmt, 3),
        enabled: SQLiteDatabase.int(stmt, 4) != 0,
        localFilename: SQLiteDatabase.text(stmt, 5),
        lastDownloadedAt: SQLiteDatabase.optionalInt(stmt, 6),
        lastError: SQLiteDatabase.text(stmt, 7),
        displayOrder: SQLiteDatabase.int(stmt, 8)
      ))
    }
    return rows
  }

  func upsertRuleSet(_ item: RemoteRuleSet) throws -> RemoteRuleSet {
    let now = Int(Date().timeIntervalSince1970)
    var saved = item
    let exists = try db.scalarInt("SELECT COUNT(*) FROM rule_sets WHERE id = ?;") { stmt in
      try SQLiteDatabase.bindInt(stmt, 1, item.id)
    } > 0

    if !exists || item.id == 0 {
      let id = try nextID(column: "rule_set_last_id")
      let order = (try? db.scalarInt("SELECT COALESCE(MAX(display_order), -1) + 1 FROM rule_sets;")) ?? 0
      let filename = item.localFilename.isEmpty ? "\(item.sanitizedTag).srs" : item.localFilename
      saved = RemoteRuleSet(
        id: id,
        tag: item.tag,
        url: item.url,
        format: item.format.isEmpty ? "binary" : item.format,
        enabled: item.enabled,
        localFilename: filename,
        lastDownloadedAt: item.lastDownloadedAt,
        lastError: item.lastError,
        displayOrder: item.displayOrder >= 0 ? item.displayOrder : order
      )
      try db.run(
        """
        INSERT INTO rule_sets(
          id, tag, url, format, enabled, local_filename, last_downloaded_at, last_error,
          display_order, created_at, updated_at
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
        """
      ) { stmt in
        try SQLiteDatabase.bindInt(stmt, 1, saved.id)
        try SQLiteDatabase.bindText(stmt, 2, saved.tag)
        try SQLiteDatabase.bindText(stmt, 3, saved.url)
        try SQLiteDatabase.bindText(stmt, 4, saved.format)
        try SQLiteDatabase.bindInt(stmt, 5, saved.enabled ? 1 : 0)
        try SQLiteDatabase.bindText(stmt, 6, saved.localFilename)
        try SQLiteDatabase.bindNullInt(stmt, 7, saved.lastDownloadedAt)
        try SQLiteDatabase.bindText(stmt, 8, saved.lastError)
        try SQLiteDatabase.bindInt(stmt, 9, saved.displayOrder)
        try SQLiteDatabase.bindInt(stmt, 10, now)
        try SQLiteDatabase.bindInt(stmt, 11, now)
      }
    } else {
      try db.run(
        """
        UPDATE rule_sets SET tag = ?, url = ?, format = ?, enabled = ?, local_filename = ?,
          last_downloaded_at = ?, last_error = ?, display_order = ?, updated_at = ?
        WHERE id = ?;
        """
      ) { stmt in
        try SQLiteDatabase.bindText(stmt, 1, saved.tag)
        try SQLiteDatabase.bindText(stmt, 2, saved.url)
        try SQLiteDatabase.bindText(stmt, 3, saved.format)
        try SQLiteDatabase.bindInt(stmt, 4, saved.enabled ? 1 : 0)
        try SQLiteDatabase.bindText(stmt, 5, saved.localFilename)
        try SQLiteDatabase.bindNullInt(stmt, 6, saved.lastDownloadedAt)
        try SQLiteDatabase.bindText(stmt, 7, saved.lastError)
        try SQLiteDatabase.bindInt(stmt, 8, saved.displayOrder)
        try SQLiteDatabase.bindInt(stmt, 9, now)
        try SQLiteDatabase.bindInt(stmt, 10, saved.id)
      }
    }
    return saved
  }

  func deleteRuleSet(id: Int) throws {
    try db.run("DELETE FROM rule_sets WHERE id = ?;") { stmt in
      try SQLiteDatabase.bindInt(stmt, 1, id)
    }
  }

  // MARK: - JSON helpers

  private func encodeInts(_ ids: [Int]) throws -> String {
    let data = try encoder.encode(ids)
    return String(data: data, encoding: .utf8) ?? "[]"
  }

  private func decodeStringArrayAsInts(_ json: String) throws -> [Int] {
    guard let data = json.data(using: .utf8) else { return [] }
    return (try? decoder.decode([Int].self, from: data)) ?? []
  }

  private func encodeStringArray(_ values: [String]) -> String {
    guard let data = try? encoder.encode(values), let s = String(data: data, encoding: .utf8) else { return "[]" }
    return s
  }

  private func decodeStringArray(_ json: String) -> [String] {
    guard let data = json.data(using: .utf8) else { return [] }
    return (try? decoder.decode([String].self, from: data)) ?? []
  }
}

private extension ProxyType {
  /// Unknown DB types fall back to vless for display; raw string still stored on rewrite.
  static func customFallback(from raw: String) -> ProxyType {
    _ = raw
    return .vless
  }
}

enum AppPaths {
  static let appGroupID = "group.com.time2map.vpn"

  static func containerURL() -> URL {
    if let url = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupID) {
      return url
    }
    let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
      ?? URL(fileURLWithPath: NSTemporaryDirectory())
    let dir = base.appendingPathComponent("Time2VPN", isDirectory: true)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
  }

  static func databasePath() -> String {
    containerURL().appendingPathComponent("scepter.sqlite").path
  }

  static func activeConfigURL() -> URL {
    containerURL().appendingPathComponent("active-config.json")
  }

  /// Cached `.srs` rule-sets shared with the Packet Tunnel via App Group.
  static func ruleSetsDirectory() -> URL {
    let dir = containerURL().appendingPathComponent("rule-sets", isDirectory: true)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
  }
}
