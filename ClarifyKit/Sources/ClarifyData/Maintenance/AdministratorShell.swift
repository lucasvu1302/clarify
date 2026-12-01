import Foundation

/// Runs the steps of one Clean that only root may take in one shell script, through osascript's `do shell script …
/// with administrator privileges`, so macOS asks for the administrator's password once for all of them. The script and
/// the dialog's words reach osascript as arguments, so nothing in them is escaped for AppleScript. Root writes into no
/// folder the user can change: what it moves goes into a folder `mktemp` makes, which the user's own process then puts
/// in the Trash (ADR-CLARIFY-2026-10-30-004, spec 30-012, D6). The script never prints a name it was given, so no name
/// can pass for the script's own words (spec 30-006, D4).
struct AdministratorShell: Sendable {
    /// What happened to one step.
    enum Result: Sendable, Equatable {
        /// Its commands all succeeded.
        case done
        /// It failed, or the script stopped before it said.
        case failed
        /// The script never ran, as the password was not given.
        case notRun
        /// Nothing ran and no password was asked: the script could not start, or the step did not fit in it.
        case notStarted
    }

    /// What one step did, and what it said: the lines it printed as `say $n <text>`, in order.
    struct StepResult: Sendable, Equatable {
        let result: Result
        let said: [String]
    }

    /// A user and a group, as `chown` takes them.
    struct Owner: Sendable, Equatable {
        let user: UInt32
        let group: UInt32
    }

    /// What became of a script.
    enum ScriptRun: Sendable, Equatable {
        /// It ran, and printed this.
        case output(String)
        /// The administrator's password was not given.
        case declined
        /// It could not start.
        case notStarted
    }

    /// The largest script one password prompt runs, in bytes: osascript takes the whole script as one argument, which
    /// `ARG_MAX` (1 MiB) bounds together with the rest of the arguments.
    static let scriptBudget = 512 * 1024

    /// The owner every folder of a staged tree must have before root gives it to the user: root, so no other
    /// account can change the tree while root works on it. The tests, which run as the user, pass their own.
    private let trustedOwner: UInt32
    private let runScript: @Sendable (_ script: String, _ prompt: String) async -> ScriptRun

    /// A shell that runs its scripts through `runScript`, which returns what a script printed, or nil when the script
    /// did not run as the password was not given.
    init(runScript: @escaping @Sendable (_ script: String, _ prompt: String) async -> String?) {
        self.init(trustedOwner: 0) { script, prompt in
            (await runScript(script, prompt)).map(ScriptRun.output) ?? .declined
        }
    }

    /// A shell whose staged trees must belong to `trustedOwner`, running its scripts through `running`.
    init(
        trustedOwner: UInt32,
        running: @escaping @Sendable (_ script: String, _ prompt: String) async -> ScriptRun
    ) {
        self.trustedOwner = trustedOwner
        self.runScript = running
    }

    /// This Mac's: osascript asks for the password, with `prompt` in its dialog, then runs the script as root. A
    /// cancelled dialog (error -128) is the password not given; any other failure means the script did not start.
    static let live = AdministratorShell(trustedOwner: 0) { script, prompt in
        let arguments = [
            "-e", "on run argv",
            "-e", "do shell script (item 1 of argv) with prompt (item 2 of argv) with administrator privileges",
            "-e", "end run", script, prompt,
        ]
        let osascript = URL(fileURLWithPath: "/usr/bin/osascript")
        guard let result = await CommandRunner().outputAndErrors(of: osascript, arguments: arguments) else {
            return .notStarted
        }
        guard result.status == 0 else {
            return String(decoding: result.errors, as: UTF8.self).contains("(-128)") ? .declined : .notStarted
        }
        return .output(String(decoding: result.output, as: UTF8.self))
    }

    /// A shell that runs nothing, for the tests whose cleanups need no administrator.
    static let unavailable = AdministratorShell { _, _ in nil }

    /// Runs `steps` in order in one script and says what happened to each: done only when the script said so, with the
    /// lines the step said. Steps past `scriptBudget` do not run and are `notStarted`.
    func run(_ steps: [String], prompt: String) async -> [StepResult] {
        guard !steps.isEmpty else { return [] }
        var size = Self.prelude(trustedOwner: trustedOwner).utf8.count
        var fitting = 0
        for (index, step) in steps.enumerated() {
            size += Self.wrap(step, index).utf8.count + 1
            guard size <= Self.scriptBudget else { break }
            fitting += 1
        }
        let notStarted = StepResult(result: .notStarted, said: [])
        guard fitting > 0 else { return steps.map { _ in notStarted } }

        let results: [StepResult]
        switch await runScript(Self.script(for: Array(steps.prefix(fitting)), trustedOwner: trustedOwner), prompt) {
        case .declined:
            results = Array(repeating: StepResult(result: .notRun, said: []), count: fitting)
        case .notStarted:
            results = Array(repeating: notStarted, count: fitting)
        case .output(let output):
            let lines = output.components(separatedBy: .newlines)
            results = (0..<fitting).map { index in
                let prefix = "say \(index) "
                return StepResult(
                    result: lines.contains("ok \(index)") ? .done : .failed,
                    said: lines.filter { $0.hasPrefix(prefix) }.map { String($0.dropFirst(prefix.count)) })
            }
        }
        return results + Array(repeating: notStarted, count: steps.count - fitting)
    }

    /// One script that defines `clarify_stage` once, then runs each step in a subshell of its own, with `n` set to the
    /// step's number, and prints `ok <n>` or `fail <n>` after it, so a step that fails stops none of the others.
    static func script(for steps: [String], trustedOwner: UInt32 = 0) -> String {
        ([prelude(trustedOwner: trustedOwner)] + steps.enumerated().map { wrap($1, $0) }).joined(separator: "\n")
    }

    private static func wrap(_ step: String, _ index: Int) -> String {
        "if (\nn=\(index)\n\(step)\n); then echo \"ok \(index)\"; else echo \"fail \(index)\"; fi"
    }

    /// `text` in single quotes for sh, its own single quotes closed and escaped.
    static func quoted(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// The step that moves every entry of `cache` into a folder named `name`, inside a new folder `mktemp` makes in
    /// `staging`, gives both to `owner`, says the path of the folder named `name`, and runs `restart` so the daemon
    /// starts a fresh cache. It fails when an entry stays behind; what moved is said all the same. Its `name` is
    /// Clarify's own, so the path it says is safe to read back.
    static func symbolCacheStep(cache: URL, staging: URL, name: String, owner: Owner, restart: String) -> String {
        """
        c=\(quoted(cache.path))
        s=$(/usr/bin/mktemp -d \(quoted(staging.path + "/clarify-symbols.XXXXXX"))) || exit 1
        d="$s"/\(quoted(name))
        /bin/mkdir "$d" || exit 1
        failed=0
        for f in "$c"/* "$c"/.[!.]*; do [ -e "$f" ] || continue; /bin/mv "$f" "$d"/ || failed=1; done
        /usr/sbin/chown -R \(owner.user):\(owner.group) "$s" || failed=1
        echo "say $n $d"
        \(restart) >/dev/null 2>&1
        exit $failed
        """
    }

    /// Whether `name` may go into a staging step: a name with a line break or another control character never does,
    /// so a step's output can never be split or forged by a name (spec 30-006, R3.b).
    static func isStageableName(_ name: String) -> Bool {
        !name.isEmpty && !name.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) }
            && !name.unicodeScalars.contains { CharacterSet.newlines.contains($0) }
    }

    /// The step that stages one `PrivilegedPathPolicy`-validated item through `clarify_stage`: see `prelude`.
    static func stageEntryStep(
        targetPath: String,
        targetName: String,
        bootout: Bool,
        requireGonePath: String? = nil,
        staging: URL,
        owner: Owner
    ) -> String {
        let parentFolder = URL(fileURLWithPath: targetPath).deletingLastPathComponent().path
        let arguments = [
            parentFolder, targetName, bootout ? "1" : "0", requireGonePath ?? "", staging.path, "\(owner.user)",
            "\(owner.group)",
        ]
        return "clarify_stage " + arguments.map(quoted).joined(separator: " ")
    }

    /// The function each stage step calls, as `clarify_stage <folder> <name> <unload 0|1> <must be gone> <staging>
    /// <user> <group>`. It stops unless the path that must be gone is gone; holds the folder by changing into it and
    /// checks it is still the folder that was checked, so a folder swapped for a link is never followed; unloads the
    /// daemon of a plist when asked; moves the item into a new `clarify-stage.` folder, relative to the held folder;
    /// puts it back, never over what took its place, when it holds a restricted, immutable or append-only node, a
    /// socket, FIFO or device, a hard link to a file outside it, or a folder another account could change (another
    /// owner, a group or other write bit, or an access control list); gives it to
    /// the user, makes it movable, and says `staged` with the folder's suffix. When it can neither go back nor be
    /// given, it stays in the folder only root may open and the step says `stranded` with the suffix. It never prints
    /// a name.
    static func prelude(trustedOwner: UInt32) -> String {
        """
        t=\(trustedOwner)
        clarify_stage() {
          p=$1; e=$2
          [ -z "$4" ] || [ ! -e "$4" ] || exit 1
          cd -P -- "$p" 2>/dev/null || exit 1
          [ "$(pwd -P)" = "$p" ] || exit 1
          [ -e "./$e" ] || [ -L "./$e" ] || exit 1
          b=1
          s=$(/usr/bin/mktemp -d "$5/clarify-stage.XXXXXX") || exit 1
          if [ "$3" = 1 ]; then /bin/launchctl bootout system "$p/$e" >/dev/null 2>&1; b=$?; fi
          if ! /bin/mv -n -- "./$e" "$s/" || { [ ! -e "$s/$e" ] && [ ! -L "$s/$e" ]; }; then
            /bin/rmdir "$s" 2>/dev/null; [ "$b" = 0 ] && /bin/launchctl bootstrap system "$p/$e" >/dev/null 2>&1; exit 1
          fi
          d="$s/$e"
          if [ -n "$(/usr/bin/find -P "$d" -flags +restricted,uchg,schg,uappnd,sappnd -print -quit 2>/dev/null)" ] \\
            || [ -n "$(/usr/bin/find -P "$d" -type d \\( ! -user "$t" -o -perm -020 -o -perm -002 -o -acl \\) -print -quit 2>/dev/null)" ] \\
            || [ -n "$(/usr/bin/find -P "$d" ! -type d ! -type f ! -type l -print -quit 2>/dev/null)" ] \\
            || ! /usr/bin/find -P "$d" ! -type d -links +1 -exec /usr/bin/stat -f '%d:%i %l' {} + 2>/dev/null \\
              | /usr/bin/awk '{c[$1]++; l[$1]=$2} END {for (k in l) if (c[k] != l[k]) exit 1}'; then
            /bin/mv -n -- "$d" ./ 2>/dev/null
            if [ -e "$d" ] || [ -L "$d" ]; then echo "say $n stranded ${s##*/clarify-stage.}"; exit 1; fi
            /bin/rmdir "$s" 2>/dev/null
            [ "$b" = 0 ] && /bin/launchctl bootstrap system "$p/$e" >/dev/null 2>&1
            exit 1
          fi
          if ! /usr/sbin/chown -RP "$6:$7" "$d" || ! /usr/sbin/chown -h "$6:$7" "$s"; then
            echo "say $n stranded ${s##*/clarify-stage.}"; exit 1
          fi
          /bin/chmod -h u+w "$d" 2>/dev/null
          /bin/chmod -h -N "$d" 2>/dev/null
          echo "say $n staged ${s##*/clarify-stage.}"
        }
        """
    }
}
