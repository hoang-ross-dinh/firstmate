## 1. Fixes
- [x] 1.1 Keep the box client certificate lines when a server re-runs `enable`.
- [x] 1.2 Default the listener inbox tool to `bin/fm-inbox.sh`.
- [x] 1.3 Map `--re -` to no task in the tailscale `send`.

## 2. Verification
- [x] 2.1 Front door tests: enable twice, and `--re -` reaching the transport as no task.
- [x] 2.2 Transport cases: the default inbox path exists, and `--re -` is delivered to a real local service.
- [x] 2.3 Update the setup guide steps and troubleshooting rows.
