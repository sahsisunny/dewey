import Core
import Foundation
import LocalAuthentication
import Speech
import Vision
#if canImport(FoundationModels)
import FoundationModels
#endif

private struct EvalExpectedItem: Codable {
    let file: String
    let kind: String
    let sender: String?
    let date: String?
    let amount: String?
}

@main
struct DeweyCLI {
    static func main() async {
        let args = Array(CommandLine.arguments.dropFirst())
        guard let subcommand = args.first else {
            printUsage()
            return
        }

        do {
            switch subcommand {
            case "doctor":
                try await runDoctor()

            case "eval":
                guard let folderArg = args.dropFirst().first else {
                    fputs("Error: missing <folder> for eval\n", stderr)
                    printUsage()
                    exit(1)
                }
                try await runEval(folderPath: folderArg)

            case "sort":
                let dbURL = try defaultDatabaseURL()
                let undoStore = try UndoLogStore(databaseURL: dbURL)
                let service = FileOperationService(undoLogStore: undoStore)
                _ = try await service.reconcileUnfinishedIntents()

                let remaining = Array(args.dropFirst())
                let dryRun = remaining.contains("--dry-run")
                guard let pathArg = remaining.first(where: { !$0.hasPrefix("--") }) else {
                    fputs("Error: missing PATH for sort\n", stderr)
                    printUsage()
                    exit(1)
                }
                let rootURL = URL(fileURLWithPath: (pathArg as NSString).expandingTildeInPath).standardizedFileURL
                let scanner = DirectoryScanner()
                let files = try scanner.scan(rootURL: rootURL)
                let suggester = ConsensusNamingEngine()
                var ops: [SuggestedOperation] = []
                for file in files {
                    let op = try await suggester.suggest(for: file, rootURL: rootURL)
                    ops.append(op)
                }
                let result = try await service.apply(operations: ops, dryRun: dryRun)
                if result.isDryRun {
                    print("Dry run (\(result.plannedOperations.count) planned):")
                    for op in result.plannedOperations {
                        print("  \(op.oldName) -> \(op.destinationFolderName)/\(op.newName)")
                    }
                } else {
                    print("Applied \(result.appliedCount) operation(s).")
                }

            case "undo":
                let dbURL = try defaultDatabaseURL()
                let undoStore = try UndoLogStore(databaseURL: dbURL)
                let service = FileOperationService(undoLogStore: undoStore)
                _ = try await service.reconcileUnfinishedIntents()
                let result = try await service.undoLastBatch()
                print("Undid \(result.undoneCount) operation(s) (\(result.conflicts.count) conflict(s), \(result.skippedCount) skipped).")

            case "history":
                let dbURL = try defaultDatabaseURL()
                let undoStore = try UndoLogStore(databaseURL: dbURL)
                let records = try await undoStore.allRecords()
                if records.isEmpty {
                    print("No file operations recorded.")
                } else {
                    for record in records {
                        print("[\(record.status.rawValue)] \(record.originalName) -> \(record.destinationPath)")
                    }
                }

            default:
                printUsage()
            }
        } catch {
            fputs("Error: \(error.localizedDescription)\n", stderr)
            exit(1)
        }
    }

    private static func runDoctor() async throws {
        print("Dewey Doctor")
        print("------------")

        var fmStatus = "unavailable"
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            fmStatus = SystemLanguageModel.default.isAvailable ? "available" : "unavailable (model not ready)"
        }
        #endif
        print("Foundation Models: \(fmStatus)")

        let visionRequest = VNRecognizeTextRequest()
        let visionSupported = (try? !visionRequest.supportedRecognitionLanguages().isEmpty) ?? false
        print("Vision:            \(visionSupported ? "available" : "unavailable")")

        let speechAuth = SFSpeechRecognizer.authorizationStatus()
        let speechAvail = SFSpeechRecognizer()?.isAvailable ?? false
        print("Speech:            \(speechAvail ? "available" : "unavailable") (auth=\(speechAuth.rawValue))")

        let laContext = LAContext()
        var laError: NSError?
        let touchIDAvailable = laContext.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &laError)
        if touchIDAvailable {
            print("Touch ID:          available")
        } else {
            let reason = laError?.localizedDescription ?? "unavailable"
            print("Touch ID:          unavailable (\(reason))")
        }

        // Live naming call on a temporary sample file
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("dewey-doctor-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let sampleURL = tempDir.appendingPathComponent("sample_gst_invoice.txt")
        let sampleBody = "TAX INVOICE\nGSTIN: 27AABCU9603R1ZM\nTotal Rs. 1,500.00\nDate: 09/12/2026"
        try Data(sampleBody.utf8).write(to: sampleURL)

        let scanned = ScannedFile(
            url: sampleURL,
            relativePath: "sample_gst_invoice.txt",
            fileName: "sample_gst_invoice.txt",
            fileExtension: "txt"
        )
        let engine = ConsensusNamingEngine()
        let result = try await engine.suggestDetailed(for: scanned)
        print("Live naming test:  \(result.suggestedFileName) [kind=\(result.kind.rawValue), confidence=\(String(format: "%.2f", result.confidence)), engine=\(result.engineName)]")
    }

    private static func runEval(folderPath: String) async throws {
        let folderURL = URL(fileURLWithPath: (folderPath as NSString).expandingTildeInPath).standardizedFileURL
        let expectedURL = folderURL.appendingPathComponent("expected.json")
        guard FileManager.default.fileExists(atPath: expectedURL.path) else {
            fputs("Error: expected.json not found in \(folderURL.path)\n", stderr)
            exit(1)
        }

        let data = try Data(contentsOf: expectedURL)
        let expectedItems = try JSONDecoder().decode([EvalExpectedItem].self, from: data)
        let expectedByFile = Dictionary(uniqueKeysWithValues: expectedItems.map { ($0.file, $0) })

        let engine = ConsensusNamingEngine()
        var perKindTotal: [String: Int] = [:]
        var perKindCorrect: [String: Int] = [:]
        var totalEvaluated = 0
        var totalKindCorrect = 0
        var senderMatches = 0
        var senderTotal = 0
        var amountMatches = 0
        var amountTotal = 0

        let contents = try FileManager.default.contentsOfDirectory(at: folderURL, includingPropertiesForKeys: [.isRegularFileKey])
        for fileURL in contents.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            let name = fileURL.lastPathComponent
            if name == "expected.json" || name.hasPrefix(".") { continue }
            guard let expected = expectedByFile[name] else { continue }

            let scanned = ScannedFile(
                url: fileURL,
                relativePath: name,
                fileName: name,
                fileExtension: fileURL.pathExtension
            )
            let result = try await engine.suggestDetailed(for: scanned)

            totalEvaluated += 1
            perKindTotal[expected.kind, default: 0] += 1
            if result.kind.rawValue == expected.kind {
                perKindCorrect[expected.kind, default: 0] += 1
                totalKindCorrect += 1
            }

            if let expectedSender = expected.sender, !expectedSender.isEmpty {
                senderTotal += 1
                if result.sender?.lowercased() == expectedSender.lowercased() {
                    senderMatches += 1
                }
            }
            if let expectedAmount = expected.amount, !expectedAmount.isEmpty {
                amountTotal += 1
                if result.amount == expectedAmount {
                    amountMatches += 1
                }
            }
        }

        print("Dewey Eval (\(totalEvaluated) file(s)):")
        for kind in perKindTotal.keys.sorted() {
            let t = perKindTotal[kind] ?? 0
            let c = perKindCorrect[kind] ?? 0
            let pct = t > 0 ? (Double(c) / Double(t) * 100.0) : 0
            print("  \(kind): \(c)/\(t) (\(String(format: "%.1f", pct))%)")
        }
        let overallPct = totalEvaluated > 0 ? (Double(totalKindCorrect) / Double(totalEvaluated) * 100.0) : 0
        print("Overall kind accuracy: \(totalKindCorrect)/\(totalEvaluated) (\(String(format: "%.1f", overallPct))%)")
        if senderTotal > 0 {
            print("Sender accuracy: \(senderMatches)/\(senderTotal)")
        }
        if amountTotal > 0 {
            print("Amount accuracy: \(amountMatches)/\(amountTotal)")
        }
    }

    private static func defaultDatabaseURL() throws -> URL {
        let appSupport = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        return appSupport
            .appendingPathComponent("Dewey", isDirectory: true)
            .appendingPathComponent("undo.sqlite")
    }

    private static func printUsage() {
        print("""
        Usage:
          dewey doctor
          dewey eval <folder>
          dewey sort PATH [--dry-run]
          dewey undo
          dewey history
        """)
    }
}
