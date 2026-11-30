#!/usr/bin/env bash
# Shared validation for the optional Claude Code main agent a dispatch profile
# may name (docs/configuration.md "Crew dispatch profiles"). Sourced by
# bin/fm-brief.sh and bin/fm-spawn.sh so the accepted spelling has one owner.
#
# fm_agent_name_valid <name>: succeeds for a plain agent name. The name lands in
# JSON settings and a brief line, so it is limited to letters, digits, dot,
# underscore, and dash, starting with a letter or digit.
fm_agent_name_valid() {
  case "${1:-}" in
    '' | *[!A-Za-z0-9._-]* | [._-]*) return 1 ;;
  esac
  return 0
}
