## Why

The strict board rule is a presence flag, `config/board-item-rule-strict`, and only the home that holds it enforces the rule.
A secondmate home never received the flag, so its board edits and publishes stayed unchecked.

## What Changes

- `board-item-rule-strict` joins the declared inheritable config set, so the config push copies the flag to every secondmate home and mirrors its absence.

Out of scope: every other config key, and switching any flag on or off.

## Capabilities

### Modified Capabilities

- `board-item-strict-rule`: the rule reaches every secondmate home.
