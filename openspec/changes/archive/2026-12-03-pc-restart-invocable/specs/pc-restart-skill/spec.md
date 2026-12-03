## MODIFIED Requirements

### Requirement: Indexed internal skill
The skill SHALL live at `.agents/skills/pc-restart/SKILL.md` with `user-invocable: true` and `metadata.internal: true`, so the captain can invoke it and agents still load it.
The skill SHALL be listed in `agent-skill-trigger-index` and in `docs/documentation-audiences.json`.
Test: `bin/fm-doc-audience-check.sh` - fails when the skill file is missing from the inventory

#### Scenario: Captain invokes the skill
- **WHEN** the captain types `/pc-restart`
- **THEN** the harness loads the skill and does not refuse the invocation

#### Scenario: Skill is classified
- **WHEN** the audience check runs on a tree that tracks the skill file
- **THEN** the check reports no unclassified skill file
