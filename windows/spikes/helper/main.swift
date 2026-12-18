import Foundation
import PilcrowCore

// PilcrowCore.exe spike (Option E): the same JSON contract as the DLL
// façade, one request per line on stdin, one reply per line on stdout.
// Requests are handled on a background thread while the main thread runs
// its run loop, so @MainActor work has somewhere to execute.

let reader = Thread {
    while let line = readLine() {
        if line.isEmpty { continue }
        let reply = SpikeFacade.handle(line)
        print(reply)
        fflush(stdout)
        if reply.contains("\"shutdown\":true") { exit(0) }
    }
    exit(0)
}
reader.start()
RunLoop.main.run()
