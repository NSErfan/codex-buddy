import Foundation

@main
enum CodexBuddyPlugin {
    static func main() async {
        do {
            let server = try MCPServer()
            while let line = readLine() {
                if let response = await server.receive(line) {
                    FileHandle.standardOutput.write(Data((response + "\n").utf8))
                }
            }
            await server.shutdown()
        } catch {
            FileHandle.standardError.write(Data("Codex Buddy: \(error.localizedDescription)\n".utf8))
        }
    }
}
