import Foundation

/// Keeping the Mac running with the lid closed. Only `pmset disablesleep` does that, and it needs an
/// administrator, so either a password prompt starts a small root helper that also turns it off again,
/// or a one-time sudo rule lets the same helper run as the user.
enum ClosedLid {
    static let lowBattery = 20
    /// sudo skips files in this folder that have a dot in their name.
    static let ruleFile = "/etc/sudoers.d/mymac-lid"

    /// Lets this user run these two exact commands without a password, and nothing else.
    /// Nil for a user name that isn't safe to write into a sudo rule.
    static func sudoRule(user: String) -> String? {
        guard user.range(of: "^[A-Za-z_][A-Za-z0-9_.-]*$", options: .regularExpression) != nil else { return nil }
        return "\(user) ALL=(root) NOPASSWD: /usr/bin/pmset -a disablesleep 0, /usr/bin/pmset -a disablesleep 1"
    }

    /// Run as root. The rule is checked by `visudo` before it's installed, because a broken one breaks `sudo`.
    static func installRuleCommand(_ rule: String) -> String {
        """
        tmp=$(/usr/bin/mktemp /private/tmp/mymac-sudoers.XXXXXX) || exit 1
        trap '/bin/rm -f "$tmp"' EXIT
        /bin/echo \(ShellRunner.quote(rule)) > "$tmp" && /usr/sbin/visudo -cf "$tmp" >/dev/null \\
          && /bin/mkdir -p /etc/sudoers.d && /usr/bin/install -m 0440 -o root -g wheel "$tmp" \(ruleFile)
        """
    }

    static let removeRuleCommand = "/bin/rm -f \(ruleFile)"

    /// Runs until the flag file is deleted, the app quits, the time is up or the battery is low,
    /// and then lets the Mac sleep again. It takes no input beyond whether the flag file exists.
    static func watchdogScript(flag: String, appPID: Int32, seconds: Int?, pmset: String = "/usr/bin/pmset",
                               interval: Int = 1, passwordless: Bool = false) -> String {
        let flag = ShellRunner.quote(flag)
        let setSleep = setSleepPrefix(pmset: pmset, passwordless: passwordless)
        let pmset = ShellRunner.quote(pmset)
        return """
        restore() { \(setSleep) 0; /bin/rm -f \(flag); }
        trap restore EXIT
        trap 'exit 0' INT TERM HUP
        end=0
        if [ \(seconds ?? 0) -gt 0 ]; then end=$(( $(/bin/date +%s) + \(seconds ?? 0) )); fi
        while [ -e \(flag) ] && /bin/kill -0 \(appPID) 2>/dev/null; do
          if [ $end -gt 0 ] && [ $(/bin/date +%s) -ge $end ]; then break; fi
          battery=$(\(pmset) -g batt)
          case "$battery" in
            *"'Battery Power'"*)
              percent=$(echo "$battery" | /usr/bin/grep -Eo '[0-9]+%' | /usr/bin/head -1 | /usr/bin/tr -d '%')
              if [ -n "$percent" ] && [ "$percent" -le \(lowBattery) ]; then break; fi ;;
          esac
          /bin/sleep \(interval)
        done
        """
    }

    /// Turn sleep off, then leave the watchdog running. Run with administrator rights, or as the user
    /// with `passwordless` once the sudo rule is installed.
    /// If the watchdog isn't alive a moment later, sleep is restored and the command fails.
    /// (No `nohup`: it can't detach in this context and fails without a word.)
    static func startCommand(flag: String, appPID: Int32, seconds: Int?, pmset: String = "/usr/bin/pmset",
                             passwordless: Bool = false) -> String {
        let watchdog = ShellRunner.quote(watchdogScript(flag: flag, appPID: appPID, seconds: seconds, pmset: pmset,
                                                        passwordless: passwordless))
        let setSleep = setSleepPrefix(pmset: pmset, passwordless: passwordless)
        return """
        \(setSleep) 1 || exit 1
        /bin/sh -c \(watchdog) </dev/null >/dev/null 2>&1 &
        helper=$!
        /bin/sleep 0.3
        /bin/kill -0 $helper 2>/dev/null || { \(setSleep) 0; exit 1; }
        """
    }

    static let restoreCommand = "/usr/bin/pmset -a disablesleep 0"

    /// Everything but the final 0 or 1.
    private static func setSleepPrefix(pmset: String, passwordless: Bool) -> String {
        (passwordless ? "/usr/bin/sudo -n " : "") + ShellRunner.quote(pmset) + " -a disablesleep"
    }

    /// Whether `pmset -g` says sleep is switched off.
    static func isSleepDisabled(_ pmsetOutput: String) -> Bool {
        pmsetOutput.split(separator: "\n").contains { line in
            let fields = line.split(whereSeparator: \.isWhitespace)
            return fields.count == 2 && fields[0] == "SleepDisabled" && fields[1] == "1"
        }
    }
}
