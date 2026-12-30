import Foundation

let arguments = CommandLine.arguments
guard arguments.count == 3, ["scan", "add", "remove"].contains(arguments[1]) else {
    print("usage: flaccovers scan|add|remove <folder>")
    exit(2)
}

var counts: [String: Int] = [:]
var failed = false
for url in CoverTool.findFLACs(in: URL(fileURLWithPath: arguments[2])) {
    var outcome: String
    do {
        switch arguments[1] {
        case "add": outcome = try CoverTool.addCover(to: url) ? "added" : "skipped"
        case "remove": outcome = try CoverTool.removeCover(from: url) ? "removed" : "skipped"
        default:
            switch CoverTool.state(of: url) {
            case .needsCover: outcome = "to do"
            case .done: outcome = "done"
            case .noCover: outcome = "no cover"
            case .foreignTag: outcome = "other ID3 tag"
            case .failed(let error): throw error
            }
        }
    } catch {
        outcome = "failed"
        failed = true
        print("\(url.lastPathComponent): \(error.localizedDescription)")
    }
    counts[outcome, default: 0] += 1
}
for (outcome, count) in counts.sorted(by: { $0.key < $1.key }) { print("\(outcome): \(count)") }
exit(failed ? 1 : 0)
