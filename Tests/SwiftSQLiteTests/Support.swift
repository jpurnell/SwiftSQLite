import Foundation
import Testing
import SwiftSQLite
import SwiftSQLiteTesting

/// The connection flavours the contract suite runs over, as SwiftDiagnosticsHub's contract suite does.
enum StoreKind: String, CaseIterable, CustomTestStringConvertible, Sendable {
    case memory
    case fileWAL
    case fileDelete

    var testDescription: String { rawValue }

    /// A database of this kind. Keep `holder` alive for the test: a file kind deletes its directory when it goes.
    func make() throws(SQLiteError) -> (database: SQLiteDatabase, holder: TemporaryDatabase?) {
        switch self {
        case .memory:
            return (try SQLiteDatabase.inMemory(), nil)
        case .fileWAL:
            let holder = try TemporaryDatabase()
            return (holder.database, holder)
        case .fileDelete:
            var configuration = SQLiteDatabase.Configuration()
            configuration.journal = .delete
            let holder = try TemporaryDatabase(configuration: configuration)
            return (holder.database, holder)
        }
    }
}

/// Runs `body` and returns the error it throws, or `nil` if it does not throw.
func thrown<T>(_ body: () async throws(SQLiteError) -> T) async -> SQLiteError? {
    do {
        _ = try await body()
        return nil
    } catch {
        return error
    }
}

extension SQLiteError {
    var isBusy: Bool { if case .busy = self { return true } else { return false } }
    var isReadOnly: Bool { if case .readOnly = self { return true } else { return false } }
    var isNotADatabase: Bool { if case .notADatabase = self { return true } else { return false } }
    var isCannotOpen: Bool { if case .cannotOpen = self { return true } else { return false } }
    var isPrepare: Bool { if case .prepare = self { return true } else { return false } }
    var isStep: Bool { if case .step = self { return true } else { return false } }
    var isConstraint: Bool { if case .constraint = self { return true } else { return false } }
}
