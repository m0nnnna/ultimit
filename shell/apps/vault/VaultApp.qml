// VaultApp.qml - VAULT, the Ultimit Bitwarden app. Instantiated once from vault-shell.qml.
//   qs -p <shell>/vault-shell.qml ipc call vault open | state | dump | closeWindow
// (shell/bin/ultimit-vault wraps these.)
import QtQuick
import Quickshell
import Quickshell.Io

Scope {
    IpcHandler {
        target: "vault"
        function open(): void { Vault.show(); }
        function state(): string { return Vault.open ? "open" : "closed"; }
        function dump(): string { return Vault.dump(); }
        function closeWindow(): void { Vault.open = false; }
    }
    VaultWindow {}
}
