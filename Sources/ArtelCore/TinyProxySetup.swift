import Foundation

public enum RemoteTinyProxyState: Equatable, Sendable {
    case running(port: String, configPath: String?)
    case installedStopped(port: String?, configPath: String?)
    case notInstalled
}

public struct RemoteConnectionReport: Equatable, Sendable {
    public let osName: String
    public let osID: String
    public let privilege: String
    public let tinyProxy: RemoteTinyProxyState

    public init(osName: String, osID: String, privilege: String, tinyProxy: RemoteTinyProxyState) {
        self.osName = osName
        self.osID = osID
        self.privilege = privilege
        self.tinyProxy = tinyProxy
    }

    public var summary: String {
        let proxyPart: String
        switch tinyProxy {
        case .running(let port, _):
            proxyPart = "TinyProxy running on port \(port)"
        case .installedStopped(let port, _):
            proxyPart = port.map { "TinyProxy installed (stopped, port \($0))" } ?? "TinyProxy installed (stopped)"
        case .notInstalled:
            proxyPart = "TinyProxy not installed"
        }
        return "Connected · \(osName) · \(proxyPart)"
    }
}

public struct TinyProxySetupResult: Equatable, Sendable {
    public enum Action: String, Equatable, Sendable {
        case alreadyRunning = "already_running"
        case startedExisting = "started_existing"
        case installedAndConfigured = "installed_and_configured"
    }

    public let osName: String
    public let osID: String
    public let action: Action
    public let remotePort: String
    public let log: [String]

    public init(osName: String, osID: String, action: Action, remotePort: String, log: [String]) {
        self.osName = osName
        self.osID = osID
        self.action = action
        self.remotePort = remotePort
        self.log = log
    }
}

public enum TinyProxySetup {
    public static func inspectScript() -> String {
        """
        set -u
        OS_NAME="Linux"
        OS_ID="unknown"
        if [ -r /etc/os-release ]; then
          OS_NAME=$(awk -F= '$1=="PRETTY_NAME"{gsub(/^"|"$/,"",$2); print $2; exit}' /etc/os-release)
          OS_ID=$(awk -F= '$1=="ID"{gsub(/^"|"$/,"",$2); print $2; exit}' /etc/os-release)
        fi
        [ -n "$OS_NAME" ] || OS_NAME=$(uname -s 2>/dev/null || echo Linux)
        [ -n "$OS_ID" ] || OS_ID="unknown"

        PRIV="no-sudo"
        if [ "$(id -u)" -eq 0 ]; then
          PRIV="root"
        elif command -v sudo >/dev/null 2>&1; then
          if sudo -n true >/dev/null 2>&1; then
            PRIV="sudo-nopass"
          else
            PRIV="sudo-pass"
          fi
        elif command -v doas >/dev/null 2>&1; then
          PRIV="doas"
        fi

        find_conf() {
          CMD_CONF=$( (ps -eo args 2>/dev/null || ps -o args 2>/dev/null) | awk '/[t]inyproxy/{for(i=1;i<NF;i++) if($i=="-c"){print $(i+1); exit}}' )
          if [ -n "$CMD_CONF" ] && [ -r "$CMD_CONF" ]; then
            printf '%s' "$CMD_CONF"
            return
          fi
          for p in /etc/tinyproxy/tinyproxy.conf /etc/tinyproxy.conf; do
            if [ -f "$p" ]; then
              printf '%s' "$p"
              return
            fi
          done
        }

        read_port() {
          CONF_FILE="$1"
          if [ -n "$CONF_FILE" ] && [ -r "$CONF_FILE" ]; then
            awk 'tolower($1)=="port" && $2 ~ /^[0-9]+$/ {print $2; exit}' "$CONF_FILE"
          fi
        }

        is_running() {
          if command -v systemctl >/dev/null 2>&1 && [ -d /run/systemd/system ]; then
            systemctl is-active --quiet tinyproxy 2>/dev/null && return 0
          fi
          if command -v rc-service >/dev/null 2>&1; then
            rc-service tinyproxy status >/dev/null 2>&1 && return 0
          fi
          if command -v pgrep >/dev/null 2>&1; then
            pgrep -x tinyproxy >/dev/null 2>&1 && return 0
          fi
          if command -v pidof >/dev/null 2>&1; then
            pidof tinyproxy >/dev/null 2>&1 && return 0
          fi
          (ps -eo args 2>/dev/null || ps -o args 2>/dev/null) | grep -q '[t]inyproxy' && return 0
          return 1
        }

        CONF=$(find_conf)
        PORT=$(read_port "$CONF")

        if is_running; then
          [ -n "$PORT" ] || PORT="8888"
          printf 'ADEL_OS:%s|%s\\n' "$OS_NAME" "$OS_ID"
          printf 'ADEL_PRIV:%s\\n' "$PRIV"
          printf 'ADEL_TP:running|%s|%s\\n' "$PORT" "$CONF"
          exit 0
        fi

        if command -v tinyproxy >/dev/null 2>&1 || [ -x /usr/sbin/tinyproxy ] || [ -x /usr/bin/tinyproxy ]; then
          printf 'ADEL_OS:%s|%s\\n' "$OS_NAME" "$OS_ID"
          printf 'ADEL_PRIV:%s\\n' "$PRIV"
          printf 'ADEL_TP:installed_stopped|%s|%s\\n' "$PORT" "$CONF"
          exit 0
        fi

        printf 'ADEL_OS:%s|%s\\n' "$OS_NAME" "$OS_ID"
        printf 'ADEL_PRIV:%s\\n' "$PRIV"
        printf 'ADEL_TP:not_installed||\\n'
        exit 0
        """
    }

    public static func setupScript(remotePort: String) throws -> String {
        guard let port = SeatbeltServer.parsePort(remotePort) else {
            throw SeatbeltServerError.invalidRemotePort
        }
        let portStr = String(port)
        return """
        set -u
        TARGET_PORT="\(portStr)"
        ADEL_SUDO_PW=""
        if [ ! -t 0 ]; then
          IFS= read -r ADEL_SUDO_PW || true
        fi

        OS_NAME="Linux"
        OS_ID="unknown"
        OS_LIKE=""
        if [ -r /etc/os-release ]; then
          OS_NAME=$(awk -F= '$1=="PRETTY_NAME"{gsub(/^"|"$/,"",$2); print $2; exit}' /etc/os-release)
          OS_ID=$(awk -F= '$1=="ID"{gsub(/^"|"$/,"",$2); print tolower($2); exit}' /etc/os-release)
          OS_LIKE=$(awk -F= '$1=="ID_LIKE"{gsub(/^"|"$/,"",$2); print tolower($2); exit}' /etc/os-release)
        fi
        [ -n "$OS_NAME" ] || OS_NAME=$(uname -s 2>/dev/null || echo Linux)
        [ -n "$OS_ID" ] || OS_ID="unknown"
        printf 'ADEL_OS:%s|%s\\n' "$OS_NAME" "$OS_ID"
        printf 'ADEL_STEP:Detected OS: %s\\n' "$OS_NAME"

        PRIV_MODE="none"
        if [ "$(id -u)" -eq 0 ]; then
          PRIV_MODE="root"
        elif command -v sudo >/dev/null 2>&1; then
          if sudo -n true >/dev/null 2>&1; then
            PRIV_MODE="sudo_nopass"
          elif [ -n "$ADEL_SUDO_PW" ] && printf '%s\\n' "$ADEL_SUDO_PW" | sudo -S -p '' true >/dev/null 2>&1; then
            PRIV_MODE="sudo_pass"
          fi
        elif command -v doas >/dev/null 2>&1; then
          PRIV_MODE="doas"
        fi

        run_root() {
          case "$PRIV_MODE" in
            root) "$@" ;;
            sudo_nopass) sudo -n "$@" ;;
            sudo_pass) printf '%s\\n' "$ADEL_SUDO_PW" | sudo -S -p '' "$@" ;;
            doas) doas "$@" ;;
            *) return 126 ;;
          esac
        }

        find_conf() {
          CMD_CONF=$( (ps -eo args 2>/dev/null || ps -o args 2>/dev/null) | awk '/[t]inyproxy/{for(i=1;i<NF;i++) if($i=="-c"){print $(i+1); exit}}' )
          if [ -n "$CMD_CONF" ] && [ -f "$CMD_CONF" ]; then
            printf '%s' "$CMD_CONF"
            return
          fi
          for p in /etc/tinyproxy/tinyproxy.conf /etc/tinyproxy.conf; do
            if [ -f "$p" ]; then
              printf '%s' "$p"
              return
            fi
          done
        }

        read_conf_value() {
          KEY="$1"
          FILE="$2"
          if [ -n "$FILE" ] && [ -r "$FILE" ]; then
            awk -v k="$KEY" 'tolower($1)==k && $2 != "" {print $2; exit}' "$FILE"
          elif [ -n "$FILE" ] && [ "$PRIV_MODE" != "none" ]; then
            run_root awk -v k="$KEY" 'tolower($1)==k && $2 != "" {print $2; exit}' "$FILE" 2>/dev/null
          fi
        }

        is_running() {
          if command -v systemctl >/dev/null 2>&1 && [ -d /run/systemd/system ]; then
            systemctl is-active --quiet tinyproxy 2>/dev/null && return 0
          fi
          if command -v rc-service >/dev/null 2>&1; then
            rc-service tinyproxy status >/dev/null 2>&1 && return 0
          fi
          if command -v pgrep >/dev/null 2>&1; then
            pgrep -x tinyproxy >/dev/null 2>&1 && return 0
          fi
          if command -v pidof >/dev/null 2>&1; then
            pidof tinyproxy >/dev/null 2>&1 && return 0
          fi
          (ps -eo args 2>/dev/null || ps -o args 2>/dev/null) | grep -q '[t]inyproxy' && return 0
          return 1
        }

        start_service() {
          if command -v systemctl >/dev/null 2>&1 && [ -d /run/systemd/system ]; then
            run_root systemctl enable tinyproxy >/dev/null 2>&1 || true
            run_root systemctl restart tinyproxy >/dev/null 2>&1
            return $?
          fi
          if command -v rc-service >/dev/null 2>&1; then
            run_root rc-update add tinyproxy default >/dev/null 2>&1 || true
            run_root rc-service tinyproxy restart >/dev/null 2>&1
            return $?
          fi
          if command -v service >/dev/null 2>&1; then
            run_root service tinyproxy restart >/dev/null 2>&1
            return $?
          fi
          return 1
        }

        wait_running() {
          i=0
          while [ "$i" -lt 8 ]; do
            is_running && return 0
            sleep 0.5
            i=$((i + 1))
          done
          return 1
        }

        EXISTING_CONF=$(find_conf)
        EXISTING_PORT=$(read_conf_value "port" "$EXISTING_CONF")

        if is_running; then
          [ -n "$EXISTING_PORT" ] || EXISTING_PORT="8888"
          printf 'ADEL_STEP:TinyProxy is already running on port %s. Preserving existing configuration.\\n' "$EXISTING_PORT"
          printf 'ADEL_RESULT:already_running|%s\\n' "$EXISTING_PORT"
          exit 0
        fi

        if command -v tinyproxy >/dev/null 2>&1 || [ -x /usr/sbin/tinyproxy ] || [ -x /usr/bin/tinyproxy ]; then
          printf 'ADEL_STEP:TinyProxy is already installed but stopped. Starting existing service without overwriting config…\\n'
          if [ "$PRIV_MODE" = "none" ]; then
            printf 'ADEL_ERROR:TinyProxy is installed but stopped, and root or sudo access is required to start it.\\n'
            exit 1
          fi
          if start_service && wait_running; then
            [ -n "$EXISTING_PORT" ] || EXISTING_PORT="8888"
            printf 'ADEL_STEP:Started existing TinyProxy on port %s. Preserving existing configuration.\\n' "$EXISTING_PORT"
            printf 'ADEL_RESULT:started_existing|%s\\n' "$EXISTING_PORT"
            exit 0
          fi
          printf 'ADEL_ERROR:TinyProxy is already installed on this server but failed to start. Check its configuration (%s) manually so Adel does not overwrite it.\\n' "${EXISTING_CONF:-/etc/tinyproxy/tinyproxy.conf}"
          exit 1
        fi

        if [ "$PRIV_MODE" = "none" ]; then
          printf 'ADEL_ERROR:Root or sudo privileges are required to install TinyProxy. Connect as root, enable passwordless sudo, or use password authentication.\\n'
          exit 1
        fi

        printf 'ADEL_STEP:Installing TinyProxy…\\n'
        PKG_OK=0
        if command -v apt-get >/dev/null 2>&1; then
          if run_root env DEBIAN_FRONTEND=noninteractive apt-get update -qq && run_root env DEBIAN_FRONTEND=noninteractive apt-get install -y -qq tinyproxy; then
            PKG_OK=1
          fi
        elif command -v dnf >/dev/null 2>&1; then
          if ! run_root dnf list --available tinyproxy >/dev/null 2>&1 && [ "$OS_ID" != "fedora" ]; then
            printf 'ADEL_STEP:Enabling EPEL repository for TinyProxy…\\n'
            run_root dnf install -y epel-release >/dev/null 2>&1 || true
          fi
          if run_root dnf install -y tinyproxy; then
            PKG_OK=1
          fi
        elif command -v yum >/dev/null 2>&1; then
          if ! run_root yum list available tinyproxy >/dev/null 2>&1; then
            printf 'ADEL_STEP:Enabling EPEL repository for TinyProxy…\\n'
            run_root yum install -y epel-release >/dev/null 2>&1 || true
          fi
          if run_root yum install -y tinyproxy; then
            PKG_OK=1
          fi
        elif command -v pacman >/dev/null 2>&1; then
          if run_root pacman -Sy --noconfirm --needed tinyproxy; then
            PKG_OK=1
          fi
        elif command -v apk >/dev/null 2>&1; then
          if run_root apk update && run_root apk add --no-cache tinyproxy; then
            PKG_OK=1
          fi
        elif command -v zypper >/dev/null 2>&1; then
          if run_root zypper --non-interactive refresh && run_root zypper --non-interactive install tinyproxy; then
            PKG_OK=1
          fi
        else
          printf 'ADEL_ERROR:Unsupported Linux distribution (%s). No supported package manager (apt, dnf, yum, pacman, apk, zypper) found.\\n' "$OS_NAME"
          exit 1
        fi

        if [ "$PKG_OK" -ne 1 ]; then
          printf 'ADEL_ERROR:Failed to install tinyproxy package on %s.\\n' "$OS_NAME"
          exit 1
        fi

        CONF=$(find_conf)
        if [ -z "$CONF" ]; then
          CONF="/etc/tinyproxy/tinyproxy.conf"
          run_root mkdir -p /etc/tinyproxy
        fi

        if [ -f "$CONF" ] && [ ! -f "${CONF}.adel-orig" ]; then
          run_root cp "$CONF" "${CONF}.adel-orig" 2>/dev/null || true
        fi

        ORIG_USER=$(read_conf_value "user" "$CONF")
        ORIG_GROUP=$(read_conf_value "group" "$CONF")
        ORIG_PID=$(read_conf_value "pidfile" "$CONF")
        ORIG_PID=$(printf '%s' "$ORIG_PID" | tr -d '"')

        TP_USER=""
        for candidate in "$ORIG_USER" tinyproxy _tinyproxy nobody; do
          if [ -n "$candidate" ] && id -u "$candidate" >/dev/null 2>&1; then
            TP_USER="$candidate"
            break
          fi
        done
        [ -n "$TP_USER" ] || TP_USER="nobody"

        TP_GROUP=""
        for candidate in "$ORIG_GROUP" tinyproxy _tinyproxy nogroup nobody; do
          if [ -n "$candidate" ]; then
            if command -v getent >/dev/null 2>&1; then
              if getent group "$candidate" >/dev/null 2>&1; then
                TP_GROUP="$candidate"
                break
              fi
            elif grep -q "^${candidate}:" /etc/group 2>/dev/null; then
              TP_GROUP="$candidate"
              break
            fi
          fi
        done
        [ -n "$TP_GROUP" ] || TP_GROUP="nobody"

        printf 'ADEL_STEP:Configuring TinyProxy on 127.0.0.1:%s (restricted to ports 443 and 80)…\\n' "$TARGET_PORT"
        TMP_CONF=$(mktemp)
        {
          printf 'User %s\\n' "$TP_USER"
          printf 'Group %s\\n' "$TP_GROUP"
          printf 'Port %s\\n' "$TARGET_PORT"
          printf 'Listen 127.0.0.1\\n'
          printf 'Timeout 600\\n'
          printf 'LogLevel Info\\n'
          printf 'Syslog On\\n'
          printf 'MaxClients 100\\n'
          printf 'Allow 127.0.0.1\\n'
          printf 'ViaProxyName "tinyproxy"\\n'
          printf 'DisableViaHeader Yes\\n'
          printf 'ConnectPort 443\\n'
          printf 'ConnectPort 80\\n'
          if [ -n "$ORIG_PID" ]; then
            printf 'PidFile "%s"\\n' "$ORIG_PID"
          fi
        } > "$TMP_CONF"
        chmod 644 "$TMP_CONF"
        if [ -n "$ORIG_PID" ]; then
          PID_DIR=$(dirname "$ORIG_PID")
          run_root mkdir -p "$PID_DIR" 2>/dev/null || true
          run_root chown "${TP_USER}:${TP_GROUP}" "$PID_DIR" 2>/dev/null || true
        fi
        run_root cp "$TMP_CONF" "$CONF"
        rm -f "$TMP_CONF"

        printf 'ADEL_STEP:Starting TinyProxy service…\\n'
        if ! start_service || ! wait_running; then
          if command -v journalctl >/dev/null 2>&1; then
            run_root journalctl -u tinyproxy -n 10 --no-pager 2>/dev/null || true
          fi
          printf 'ADEL_ERROR:TinyProxy was installed and configured, but the service failed to start.\\n'
          exit 1
        fi

        printf 'ADEL_STEP:TinyProxy is active on 127.0.0.1:%s.\\n' "$TARGET_PORT"
        printf 'ADEL_RESULT:installed_and_configured|%s\\n' "$TARGET_PORT"
        exit 0
        """
    }

    public static func parseInspectOutput(_ stdout: String) -> RemoteConnectionReport? {
        var osName = "Linux"
        var osID = "unknown"
        var privilege = "no-sudo"
        var tinyProxy: RemoteTinyProxyState?

        for rawLine in stdout.split(whereSeparator: \.isNewline) {
            let line = String(rawLine)
            if line.hasPrefix("ADEL_OS:") {
                let parts = line.dropFirst("ADEL_OS:".count).split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
                if let first = parts.first, !first.isEmpty { osName = String(first) }
                if parts.count > 1, !parts[1].isEmpty { osID = String(parts[1]) }
            } else if line.hasPrefix("ADEL_PRIV:") {
                privilege = String(line.dropFirst("ADEL_PRIV:".count))
            } else if line.hasPrefix("ADEL_TP:") {
                let parts = line.dropFirst("ADEL_TP:".count).split(separator: "|", maxSplits: 2, omittingEmptySubsequences: false)
                let state = parts.first.map(String.init) ?? ""
                let port = parts.count > 1 && !parts[1].isEmpty ? String(parts[1]) : nil
                let conf = parts.count > 2 && !parts[2].isEmpty ? String(parts[2]) : nil
                switch state {
                case "running":
                    tinyProxy = .running(port: port ?? "8888", configPath: conf)
                case "installed_stopped":
                    tinyProxy = .installedStopped(port: port, configPath: conf)
                case "not_installed":
                    tinyProxy = .notInstalled
                default:
                    break
                }
            }
        }
        guard let tinyProxy else { return nil }
        return RemoteConnectionReport(osName: osName, osID: osID, privilege: privilege, tinyProxy: tinyProxy)
    }

    public static func parseSetupOutput(_ stdout: String, stderr: String = "") -> Result<TinyProxySetupResult, SeatbeltServerError> {
        var osName = "Linux"
        var osID = "unknown"
        var steps: [String] = []
        var parsedResult: (TinyProxySetupResult.Action, String)?
        var parsedError: String?

        for rawLine in stdout.split(whereSeparator: \.isNewline) {
            let line = String(rawLine)
            if line.hasPrefix("ADEL_OS:") {
                let parts = line.dropFirst("ADEL_OS:".count).split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
                if let first = parts.first, !first.isEmpty { osName = String(first) }
                if parts.count > 1, !parts[1].isEmpty { osID = String(parts[1]) }
            } else if line.hasPrefix("ADEL_STEP:") {
                steps.append(String(line.dropFirst("ADEL_STEP:".count)))
            } else if line.hasPrefix("ADEL_RESULT:") {
                let parts = line.dropFirst("ADEL_RESULT:".count).split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
                if let rawAction = parts.first.map(String.init),
                   let action = TinyProxySetupResult.Action(rawValue: rawAction),
                   parts.count > 1,
                   let port = SeatbeltServer.parsePort(String(parts[1])) {
                    parsedResult = (action, String(port))
                }
            } else if line.hasPrefix("ADEL_ERROR:") {
                parsedError = String(line.dropFirst("ADEL_ERROR:".count))
            }
        }

        if let parsedError {
            return .failure(.setupFailed(parsedError))
        }
        if let (action, port) = parsedResult {
            return .success(TinyProxySetupResult(osName: osName, osID: osID, action: action, remotePort: port, log: steps))
        }
        let detail = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        return .failure(.setupFailed(detail.isEmpty ? "Remote setup ended without reporting a status." : detail))
    }

    public static func testConnection(server: SeatbeltServer,
                                      password: String? = nil,
                                      passphrase: String? = nil,
                                      environment: [String: String] = ProcessInfo.processInfo.environment,
                                      askpassHelper: String? = nil) throws -> RemoteConnectionReport {
        let result = try SeatbeltSSH.runScript(inspectScript(),
                                               on: server,
                                               password: password,
                                               passphrase: passphrase,
                                               baseEnvironment: environment,
                                               askpassHelper: askpassHelper,
                                               timeout: 20)
        guard result.ok else {
            throw SeatbeltServerError.sshFailed(SeatbeltSSH.describeFailure(stderr: result.stderr, authMethod: server.authMethod))
        }
        guard let report = parseInspectOutput(result.stdout) else {
            throw SeatbeltServerError.sshFailed("Connected over SSH, but could not inspect the remote host.")
        }
        return report
    }

    public static func runSetup(server: SeatbeltServer,
                                password: String? = nil,
                                passphrase: String? = nil,
                                environment: [String: String] = ProcessInfo.processInfo.environment,
                                askpassHelper: String? = nil) throws -> TinyProxySetupResult {
        let script = try setupScript(remotePort: server.trimmedRemotePort)
        let result = try SeatbeltSSH.runScript(script,
                                               on: server,
                                               password: password,
                                               passphrase: passphrase,
                                               baseEnvironment: environment,
                                               askpassHelper: askpassHelper,
                                               timeout: 240)
        let parsed = parseSetupOutput(result.stdout, stderr: result.stderr)
        switch parsed {
        case .success(let setup):
            guard result.ok else {
                throw SeatbeltServerError.setupFailed(SeatbeltSSH.describeFailure(stderr: result.stderr, authMethod: server.authMethod))
            }
            return setup
        case .failure(let error):
            if !result.ok && !result.stdout.contains("ADEL_ERROR:") {
                throw SeatbeltServerError.sshFailed(SeatbeltSSH.describeFailure(stderr: result.stderr, authMethod: server.authMethod))
            }
            throw error
        }
    }
}
