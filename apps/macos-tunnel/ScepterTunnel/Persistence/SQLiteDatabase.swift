import Foundation
import SQLite3

enum SQLiteError: Error, LocalizedError {
  case openFailed(String)
  case prepareFailed(String)
  case stepFailed(String)
  case bindFailed(String)

  var errorDescription: String? {
    switch self {
    case .openFailed(let m), .prepareFailed(let m), .stepFailed(let m), .bindFailed(let m):
      return m
    }
  }
}

/// Minimal SQLite3 wrapper (no third-party deps — portable schema lives in docs/SCHEMA.md).
final class SQLiteDatabase {
  private var db: OpaquePointer?

  init(path: String) throws {
    if sqlite3_open_v2(path, &db, SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX, nil) != SQLITE_OK {
      let msg = String(cString: sqlite3_errmsg(db))
      sqlite3_close(db)
      db = nil
      throw SQLiteError.openFailed(msg)
    }
    try exec("PRAGMA foreign_keys = ON;")
    try exec("PRAGMA journal_mode = WAL;")
  }

  deinit {
    if let db {
      sqlite3_close(db)
    }
  }

  func exec(_ sql: String) throws {
    var err: UnsafeMutablePointer<CChar>?
    if sqlite3_exec(db, sql, nil, nil, &err) != SQLITE_OK {
      let msg = err.map { String(cString: $0) } ?? "exec failed"
      sqlite3_free(err)
      throw SQLiteError.stepFailed(msg)
    }
  }

  @discardableResult
  func run(_ sql: String, bind: ((OpaquePointer) throws -> Void)? = nil) throws -> Int64 {
    var stmt: OpaquePointer?
    guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
      throw SQLiteError.prepareFailed(String(cString: sqlite3_errmsg(db)))
    }
    defer { sqlite3_finalize(stmt) }
    if let bind {
      try bind(stmt)
    }
    let rc = sqlite3_step(stmt)
    guard rc == SQLITE_DONE || rc == SQLITE_ROW else {
      throw SQLiteError.stepFailed(String(cString: sqlite3_errmsg(db)))
    }
    return sqlite3_last_insert_rowid(db)
  }

  func query(_ sql: String, bind: ((OpaquePointer) throws -> Void)? = nil, row: (OpaquePointer) throws -> Void) throws {
    var stmt: OpaquePointer?
    guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
      throw SQLiteError.prepareFailed(String(cString: sqlite3_errmsg(db)))
    }
    defer { sqlite3_finalize(stmt) }
    if let bind {
      try bind(stmt)
    }
    while true {
      let rc = sqlite3_step(stmt)
      if rc == SQLITE_ROW {
        try row(stmt)
      } else if rc == SQLITE_DONE {
        break
      } else {
        throw SQLiteError.stepFailed(String(cString: sqlite3_errmsg(db)))
      }
    }
  }

  func scalarInt(_ sql: String, bind: ((OpaquePointer) throws -> Void)? = nil) throws -> Int {
    var value = 0
    try query(sql, bind: bind) { stmt in
      value = Int(sqlite3_column_int64(stmt, 0))
    }
    return value
  }

  static func bindText(_ stmt: OpaquePointer, _ index: Int32, _ value: String) throws {
    let rc = value.withCString { cstr in
      sqlite3_bind_text(stmt, index, cstr, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
    }
    if rc != SQLITE_OK {
      throw SQLiteError.bindFailed("bind text \(index)")
    }
  }

  static func bindInt(_ stmt: OpaquePointer, _ index: Int32, _ value: Int) throws {
    if sqlite3_bind_int64(stmt, index, Int64(value)) != SQLITE_OK {
      throw SQLiteError.bindFailed("bind int \(index)")
    }
  }

  static func bindNullInt(_ stmt: OpaquePointer, _ index: Int32, _ value: Int?) throws {
    if let value {
      try bindInt(stmt, index, value)
    } else if sqlite3_bind_null(stmt, index) != SQLITE_OK {
      throw SQLiteError.bindFailed("bind null \(index)")
    }
  }

  static func bindDouble(_ stmt: OpaquePointer, _ index: Int32, _ value: Double) throws {
    if sqlite3_bind_double(stmt, index, value) != SQLITE_OK {
      throw SQLiteError.bindFailed("bind double \(index)")
    }
  }

  static func bindNullDouble(_ stmt: OpaquePointer, _ index: Int32, _ value: Double?) throws {
    if let value {
      try bindDouble(stmt, index, value)
    } else if sqlite3_bind_null(stmt, index) != SQLITE_OK {
      throw SQLiteError.bindFailed("bind null \(index)")
    }
  }

  static func text(_ stmt: OpaquePointer, _ index: Int32) -> String {
    guard let c = sqlite3_column_text(stmt, index) else { return "" }
    return String(cString: c)
  }

  static func int(_ stmt: OpaquePointer, _ index: Int32) -> Int {
    Int(sqlite3_column_int64(stmt, index))
  }

  static func optionalInt(_ stmt: OpaquePointer, _ index: Int32) -> Int? {
    if sqlite3_column_type(stmt, index) == SQLITE_NULL { return nil }
    return Int(sqlite3_column_int64(stmt, index))
  }

  static func optionalDouble(_ stmt: OpaquePointer, _ index: Int32) -> Double? {
    if sqlite3_column_type(stmt, index) == SQLITE_NULL { return nil }
    return sqlite3_column_double(stmt, index)
  }
}
