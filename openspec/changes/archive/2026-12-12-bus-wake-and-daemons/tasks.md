## 1. Build
- [x] 1.1 `fm-bus.sh run serve|listen` (D-1).
- [x] 1.2 launchd agent on enable, removal on disable, status line, `ensure-agent` (D-2, D-3, D-4).
- [x] 1.3 Session start calls `ensure-agent` (D-5).
- [x] 1.4 Supervision check and box recovery (W-4, D-7): built by the supervision change, specified here.

## 2. Tests (fake launchctl, fake transport, temporary HOME)
- [x] 2.1 `run` for both roles, its refusals and the inbox path.
- [x] 2.2 Plist keys, no schedule key, label, move, name clash, disable, `ensure-agent`.
- [x] 2.3 The guide holds the units with `Restart=always` and `PrivateTmp=false` and no timer (D-6, D-8).

## 3. Docs
- [x] 3.1 Setup guide sections 3.6 to 3.8 and the troubleshooting rows (W-5, D-6).
- [x] 3.2 `docs/remote-message-bus.md` section "Daemons and idle wake".
- [x] 3.3 `design.md` with D1 to D35 (S-1).
