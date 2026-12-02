import Foundation
import WallmonCore

func printUsage() {
    FileHandle.standardError.write(Data("usage: wallmon\n".utf8))
}

let args = Array(CommandLine.arguments.dropFirst())
switch args.first {
default:
    printUsage()
    exit(64)
}
