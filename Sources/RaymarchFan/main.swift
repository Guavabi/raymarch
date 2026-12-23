// raymarch-fan: sets fan speeds through the SMC, which takes writes only from root. The fans extension
// installs a copy owned by root with the setuid bit, so it does only this: no environment, no files.
//   raymarch-fan status            one line per fan: index actual minimum maximum target auto|manual
//   raymarch-fan set RPM [FAN]     run every fan (or fan FAN) at RPM, clamped to its range
//   raymarch-fan auto              give the fans back to macOS
import Darwin
import SMC

func fail(_ message: String, _ code: Int32 = 1) -> Never {
    fputs("raymarch-fan: \(message)\n", stderr)
    exit(code)
}

let args = Array(CommandLine.arguments.dropFirst())
// The SMC wants the effective user to be root; make the real one root too when setuid allows it.
if geteuid() == 0 { _ = setuid(0) }

let smc: SMC
do { smc = try SMC() } catch { fail("\(error)") }

do {
    switch args.first {
    case "status" where args.count == 1:
        for f in SMCFans.read(smc) {
            print("\(f.index) \(Int(f.actual)) \(Int(f.minimum)) \(Int(f.maximum)) \(Int(f.target)) \(f.manual ? "manual" : "auto")")
        }
    case "set" where args.count == 2 || args.count == 3:
        guard let rpm = Double(args[1]), rpm.isFinite, rpm >= 0, rpm <= 20_000 else { fail("bad speed \(args[1])", 2) }
        var index: Int?
        if args.count == 3 {
            guard let i = Int(args[2]), (0..<8).contains(i) else { fail("bad fan \(args[2])", 2) }
            index = i
        }
        try SMCFans.set(smc, rpm: rpm, index: index)
    case "auto" where args.count == 1:
        try SMCFans.automatic(smc)
    default:
        fail("usage: raymarch-fan status | set RPM [FAN] | auto", 2)
    }
} catch {
    fail("\(error)")
}
