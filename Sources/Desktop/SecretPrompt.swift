import Foundation
#if os(Windows)
import WinSDK
#endif

/// Reads a secret from standard input. Arguments are visible to other programs
/// and stay in the shell history.
enum SecretPrompt {
    /// One line from a pipe or file, or typed without echo at a terminal.
    static func readLine(prompt: String) -> String? {
#if os(Windows)
        let input = GetStdHandle(STD_INPUT_HANDLE)
        var mode: DWORD = 0
        guard GetConsoleMode(input, &mode) else { return Swift.readLine() }
        FileHandle.standardError.write(Data(prompt.utf8))
        _ = SetConsoleMode(input, mode & ~DWORD(ENABLE_ECHO_INPUT))
        defer {
            _ = SetConsoleMode(input, mode)
            FileHandle.standardError.write(Data("\n".utf8))
        }
        return Swift.readLine()
#else
        guard isatty(STDIN_FILENO) == 1 else { return Swift.readLine() }
        return getpass(prompt).map { String(cString: $0) }
#endif
    }
}
