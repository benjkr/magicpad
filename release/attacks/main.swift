import ApplicationServices
import CoreGraphics
import Foundation

// Stands in for MagicPad in attacks.sh: an app with its permissions, which starts things with MagicPad's own code.

setbuf(stdout, nil)
if CommandLine.arguments.contains("--installer") {
    print(Sealed.installer ?? "")
    exit(0)
}
func check(_ what: String, _ isTrue: Bool) { print("\(isTrue ? "ok  " : "FAIL")  \(what)") }
let foreign = CommandLine.arguments[1]
func says(_ data: Data?) -> String { data.map { String(decoding: $0, as: UTF8.self) } ?? "nothing" }
let nothing = "accessibility=false screen=false secret=false\n"

// Something that is open here, and must not be passed on.
_ = dup2(open("/etc/hosts", O_RDONLY), 9)

check("control: the stand-in may use Accessibility and record the screen", AXIsProcessTrusted() && CGPreflightScreenCaptureAccess())
let process = Process(), pipe = Pipe()
process.executableURL = URL(fileURLWithPath: foreign)
process.standardOutput = pipe
try? process.run()
check("control: started in the usual way, a foreign program may do the same", says(pipe.fileHandleForReading.readDataToEndOfFile()).contains("accessibility=true screen=true"))

func run(_ path: String, _ words: [String] = [], rule: String? = nil) -> Result<Data?, Error> { Result { try Program.output(of: path, words, limit: 10, rule: rule) } }
func answer(_ result: Result<Data?, Error>) -> String { says((try? result.get()) ?? nil) }
check("a foreign program that MagicPad starts gets nothing", answer(run(foreign)) == nothing)
check("nor through a script", answer(run("/bin/bash", ["-c", "\"$0\"", foreign])) == nothing)
check("nor through osascript", answer(run("/usr/bin/osascript", ["-e", "do shell script \"'\(foreign)'\""])).hasPrefix(nothing.dropLast()))

// Spotify's rule, with a program that only has the name.
let spotify = "anchor apple generic and certificate leaf[subject.OU] = \"2FNC3A47ZF\" and identifier \"spotify_cli\""
var wasRefused = false
if case .failure(Program.Failure.otherSignature) = run(foreign, rule: spotify) { wasRefused = true }
check("a program that only calls itself spotify_cli never runs", wasRefused)
if case .failure(Program.Failure.otherSignature) = run("/bin/echo", ["ran"], rule: spotify) { wasRefused = true } else { wasRefused = false }
check("nor does one that someone else has signed", wasRefused)
check("control: with the right signature it runs", answer(run("/bin/echo", ["ran"], rule: "anchor apple and identifier \"com.apple.echo\"")) == "ran\n")
check("one that never ends is stopped", { let start = Date(); _ = try? Program.output(of: "/bin/sleep", ["60"], limit: 0.5); return -start.timeIntervalSinceNow < 3 }())
check("one that says too much too", ((try? Program.output(of: "/usr/bin/yes", [], limit: 5, most: 100_000)) ?? nil) == nil)

// The helper of this app is liar.sh, which gives another wrong answer each time.
for lie in ["huge", "minus", "short", "wide", "noise", "silent", "gone"] {
    check("a program for pictures that lies gets nowhere: \(lie)", Pictures.shared.picture(from: Data(lie.utf8), side: 100) == nil)
}
check("control: an honest answer is a picture", Pictures.shared.picture(from: Data("honest".utf8), side: 100)?.width == 1)
print("done")
