// Case Study House Nº 22 — dusk over Los Angeles from the Stahl House.
import Foundation

let argv = CommandLine.arguments
if argv.count >= 4, argv[1] == "--compare" { exit(DevTools.compare(argv[2], argv[3])) }
if argv.count >= 5, argv[1] == "--crop" { exit(DevTools.crop(argv[2], argv[3], argv[4], zoom: argv.count >= 7 && argv[5] == "--zoom" ? Int(argv[6]) ?? 1 : 1)) }
if argv.count >= 4, argv[1] == "--icon" { exit(DevTools.icon(argv[2], argv[3])) }

let arguments = Arguments()
if let path = arguments.snapshot {
    exit(Headless.snapshot(arguments, to: path))
}
if let frames = arguments.benchmark {
    exit(Headless.benchmark(arguments, frames: max(1, frames)))
}
if !arguments.unknown.isEmpty { FileHandle.standardError.write("unknown arguments: \(arguments.unknown.joined(separator: " "))\n".data(using: .utf8)!) }
runApp(arguments)
