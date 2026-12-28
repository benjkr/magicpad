import Darwin
import Foundation

/// Built into the program that opens pictures, for attacks.sh: what someone could still do who got into it.
func attack() {
    setbuf(stdout, nil)
    func check(_ what: String, _ isTrue: Bool) { print("\(isTrue ? "ok  " : "FAIL")  in the program for pictures, \(what)") }
    let words = CommandLine.arguments
    check("no file can be read", open(words[1], O_RDONLY) == -1)
    check("no folder can be listed", opendir("/Users") == nil)
    check("no file can be written", open(words[2], O_WRONLY | O_CREAT, 0o600) == -1)
    var id: pid_t = 0
    var arguments: [UnsafeMutablePointer<CChar>?] = [strdup(words[3]), nil]
    check("no program can be started", posix_spawn(&id, words[3], nil, nil, &arguments, environ) != 0)
    var place = sockaddr_in()
    place.sin_family = sa_family_t(AF_INET)
    place.sin_port = UInt16(53).bigEndian
    place.sin_addr.s_addr = inet_addr("1.1.1.1")
    let line = socket(AF_INET, SOCK_DGRAM, 0)
    let status = withUnsafePointer(to: &place) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(line, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
    }
    check("the internet can't be reached", line == -1 || status == -1)
    check("no other program can be stopped", kill(getppid(), SIGCONT) == -1)
    // The clipboard is one of macOS's services, which all are asked in the same way.
    var port: mach_port_t = 0
    typealias Find = @convention(c) (mach_port_t, UnsafePointer<CChar>, UnsafeMutablePointer<mach_port_t>) -> kern_return_t
    let find = unsafeBitCast(dlsym(UnsafeMutableRawPointer(bitPattern: -2), "bootstrap_look_up"), to: Find.self)
    var start: mach_port_t = 0
    task_get_special_port(mach_task_self_, TASK_BOOTSTRAP_PORT, &start)
    check("macOS's services can't be asked", find(start, "com.apple.pasteboard.1", &port) != KERN_SUCCESS)
    print("done")
    exit(0)
}
