import Foundation
import Testing
@testable import AITokenBar

/// Gerçek veriyle ölçüm; olağan test koşusunda çalışmaz: `AITOKENBAR_BENCH=1 scripts/test.sh`.
/// Bu Mac'teki Claude Code kayıtlarını okur, hiçbir şeyi değiştirmez; ek yazma denemesi geçici bir kopyada yapılır.
private func footprintMB() -> Double {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
    let kr = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
    }
    return kr == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : -1
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["AITOKENBAR_BENCH"] != nil))
func claudeCodeReadCost() async throws {
    let fm = FileManager.default
    let real = ClaudeCodeProvider.roots()
    let since = Date().addingTimeInterval(-32 * 86400)

    // 1) Bütün kayıtların ilk okunuşu ve hemen ardından ikinci okunuş.
    let provider = ClaudeCodeProvider(roots: real)
    let f0 = footprintMB(); var t = Date()
    let cold = try await provider.fetch(since: since, secret: nil)
    let coldTime = Date().timeIntervalSince(t); let f1 = footprintMB()
    t = Date()
    _ = try await provider.fetch(since: since, secret: nil)
    let warmTime = Date().timeIntervalSince(t)
    print(String(format: "BENCH ilk okuma: %d kayıt, %.2f sn, bellek %.0f → %.0f MB; ikinci okuma %.2f sn", cold.count, coldTime, f0, f1, warmTime))

    // 2) En büyük dosyanın kopyasına tek satır eklenince yeniden okumanın bedeli.
    let files = real.flatMap { LogScan.jsonlFiles(in: $0, modifiedSince: since) }
    guard let biggest = files.max(by: { $0.1.size < $1.1.size }) else { return }
    let root = fm.temporaryDirectory.appendingPathComponent("aitb-bench-\(UUID().uuidString)")
    let dir = root.appendingPathComponent("p")
    try fm.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }
    let copy = dir.appendingPathComponent("big.jsonl")
    try fm.copyItem(at: biggest.0, to: copy)
    let one = ClaudeCodeProvider(roots: [root])
    t = Date()
    let before = try await one.fetch(since: since, secret: nil)
    let fullTime = Date().timeIntervalSince(t)
    let line = #"{"timestamp":"\#(Dates.isoString(Date()))","requestId":"bench","message":{"id":"bench-1","model":"claude-opus-5-5","usage":{"input_tokens":7,"output_tokens":3}}}"# + "\n"
    let h = try FileHandle(forWritingTo: copy); try h.seekToEnd(); try h.write(contentsOf: Data(line.utf8)); try h.close()
    let f2 = footprintMB(); t = Date()
    let after = try await one.fetch(since: since, secret: nil)
    let appendTime = Date().timeIntervalSince(t); let f3 = footprintMB()
    print(String(format: "BENCH en büyük dosya %.1f MB: tam okuma %.3f sn; 1 satır eklenince %.3f sn (kayıt %d → %d), bellek %.0f → %.0f MB",
                 Double(biggest.1.size) / 1_048_576, fullTime, appendTime, before.count, after.count, f2, f3))
    #expect(after.count == before.count + 1)
}

/// Bu Mac'teki OpenCode veritabanının okunabildiğini gösterir (yalnızca sayılar yazılır).
@Test(.enabled(if: ProcessInfo.processInfo.environment["AITOKENBAR_BENCH"] != nil))
func openCodeLiveRead() async throws {
    guard FileManager.default.fileExists(atPath: OpenCodeProvider.databaseURL().path) else { print("BENCH OpenCode: veritabanı yok"); return }
    let records = try await OpenCodeProvider().fetch(since: Date().addingTimeInterval(-32 * 86400), secret: nil)
    let total = records.reduce(0) { $0 + $1.tokens.total }
    print("BENCH OpenCode: \(records.count) kayıt, \(total) token, modeller: \(Set(records.map(\.model)).sorted())")
}
