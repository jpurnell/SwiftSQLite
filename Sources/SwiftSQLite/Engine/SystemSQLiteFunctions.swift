import Foundation
#if canImport(Darwin)
import SQLite3
#else
import CSwiftSQLite
#endif

// The C callbacks behind SQLiteFunction, for the system SQLite. Everything here is the engine's business: a different engine registers
// functions its own way, and nothing above ``SQLiteConnection`` knows these exist.

/// The user data SQLite hands back to every callback of one registered function. Retained once at registration and released by SQLite's
/// destructor callback when the function is dropped or the connection closes.
private final class FunctionBox {
    let function: SQLiteFunction
    init(_ function: SQLiteFunction) { self.function = function }
}

/// One group's state. SQLite owns a pointer-sized block per group (`sqlite3_aggregate_context`); this object is retained into it.
private final class AggregateBox {
    var state: any SQLiteAggregate
    /// Set once `step` has failed, so no further rows are folded in and `finalize` is not called on a broken state.
    var failed = false
    init(_ state: any SQLiteAggregate) { self.state = state }
}

private let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

private func argument(_ value: OpaquePointer?) throws(SQLiteError) -> SQLiteValue {
    guard let value else { return .null }
    switch sqlite3_value_type(value) {
    case SQLITE_INTEGER:
        return .integer(sqlite3_value_int64(value))
    case SQLITE_FLOAT:
        return .real(sqlite3_value_double(value))
    case SQLITE_TEXT:
        guard let pointer = sqlite3_value_text(value) else {
            throw .step(code: SQLiteResultCode.noMemory, message: "SQLite returned no text for a TEXT argument")
        }
        let count = Int(sqlite3_value_bytes(value))
        return .text(String(decoding: UnsafeBufferPointer(start: pointer, count: count), as: UTF8.self))
    case SQLITE_BLOB:
        let count = Int(sqlite3_value_bytes(value))
        guard count > 0 else { return .blob([]) }
        guard let pointer = sqlite3_value_blob(value) else {
            throw .step(code: SQLiteResultCode.noMemory, message: "SQLite returned no bytes for a BLOB argument")
        }
        return .blob(Array(UnsafeRawBufferPointer(start: pointer, count: count)))
    default:
        return .null
    }
}

private func setResult(_ context: OpaquePointer, _ value: SQLiteValue) {
    switch value {
    case .integer(let integer):
        sqlite3_result_int64(context, integer)
    case .real(let real):
        sqlite3_result_double(context, real)
    case .text(let text):
        let count = text.utf8.count
        guard count <= Int(Int32.max) else { sqlite3_result_error_toobig(context); return }
        sqlite3_result_text(context, text, Int32(count), transient)
    case .blob(let bytes):
        guard bytes.count <= Int(Int32.max) else { sqlite3_result_error_toobig(context); return }
        if bytes.isEmpty {
            sqlite3_result_zeroblob(context, 0)
        } else {
            resultBlob(context, bytes)
        }
    case .null:
        sqlite3_result_null(context)
    }
}

/// SQLITE_TRANSIENT copies the bytes before the call returns, so the pointer does not outlive the closure.
private func resultBlob(_ context: OpaquePointer, _ bytes: [UInt8]) {
    let length = Int32(clamping: bytes.count)
    bytes.withUnsafeBytes { buffer in
        let target = context
        return sqlite3_result_blob(target, buffer.baseAddress, length, transient)
    }
}

private func fail(_ context: OpaquePointer, _ error: SQLiteError) {
    sqlite3_result_error(context, "\(error)", -1)
}

/// The function a callback belongs to.
private func registeredFunction(_ context: OpaquePointer) -> SQLiteFunction? {
    guard let userData = sqlite3_user_data(context) else { return nil }
    return Unmanaged<FunctionBox>.fromOpaque(userData).takeUnretainedValue().function
}

/// The pointer-sized slot SQLite keeps for this group, or `nil` when none exists (and `create` is false, or memory ran out).
private func slot(_ context: OpaquePointer, create: Bool) -> UnsafeMutablePointer<UnsafeMutableRawPointer?>? {
    let size = Int32(MemoryLayout<UnsafeMutableRawPointer?>.size)
    guard let raw = sqlite3_aggregate_context(context, create ? size : 0) else { return nil }
    return raw.assumingMemoryBound(to: UnsafeMutableRawPointer?.self)
}

private func aggregateStep(_ context: OpaquePointer?, _ count: Int32, _ values: UnsafeMutablePointer<OpaquePointer?>?) {
    guard let context, let function = registeredFunction(context) else { return }
    guard let slot = slot(context, create: true) else { sqlite3_result_error_nomem(context); return }
    let box: AggregateBox
    if let existing = slot.pointee {
        box = Unmanaged<AggregateBox>.fromOpaque(existing).takeUnretainedValue()
    } else {
        box = AggregateBox(function.makeState())
        slot.pointee = Unmanaged.passRetained(box).toOpaque()
    }
    guard !box.failed else { return }
    let outcome = Result<Void, SQLiteError> { () throws(SQLiteError) in
        var arguments: [SQLiteValue] = []
        arguments.reserveCapacity(Int(count))
        for index in 0..<Int(count) { arguments.append(try argument(values?[index])) }
        try box.state.step(arguments)
    }
    // A C callback cannot throw: the failure is handed to SQLite, which fails the statement and reports it to the caller.
    if case .failure(let error) = outcome {
        box.failed = true
        fail(context, error)
    }
}

private func aggregateFinal(_ context: OpaquePointer?) {
    guard let context, let function = registeredFunction(context) else { return }
    // SQLite also calls this to release a group whose statement was reset or failed, so the state is always taken out of the slot and
    // released here, which is what stops it leaking. With no row stepped there is no slot and a fresh state answers.
    var owned: AggregateBox?
    if let slot = slot(context, create: false), let raw = slot.pointee {
        owned = Unmanaged<AggregateBox>.fromOpaque(raw).takeRetainedValue()
        slot.pointee = nil
    }
    let box = owned ?? AggregateBox(function.makeState())
    guard !box.failed else { return }
    switch Result<SQLiteValue, SQLiteError>(catching: { () throws(SQLiteError) in try box.state.finalize() }) {
    case .success(let value): setResult(context, value)
    case .failure(let error): fail(context, error)
    }
}

private func releaseFunction(_ userData: UnsafeMutableRawPointer?) {
    guard let userData else { return }
    Unmanaged<FunctionBox>.fromOpaque(userData).release()
}

extension SystemSQLiteConnection {
    /// Registers an aggregate on this connection; ``SystemSQLiteConnection/register(_:)`` forwards here.
    func registerAggregate(_ function: SQLiteFunction) throws(SQLiteError) {
        let handle = try liveHandle()
        var flags = SQLITE_UTF8
        if function.isDeterministic { flags |= SQLITE_DETERMINISTIC }
        let userData = Unmanaged.passRetained(FunctionBox(function)).toOpaque()
        // On failure SQLite calls the destructor itself, so the box is released exactly once either way.
        let code = sqlite3_create_function_v2(
            handle, function.name, Int32(function.argumentCount), flags, userData, nil, aggregateStep, aggregateFinal, releaseFunction)
        guard code == SQLITE_OK else { throw Self.error(handle, code: code) }
    }
}
