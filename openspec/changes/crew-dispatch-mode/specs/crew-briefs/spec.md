## ADDED Requirements

### Requirement: Agent conventions section
WHEN `fm-brief.sh` scaffolds a brief with `--agent`, the `# Conventions` section SHALL tell the worker to do the coding or review through that agent.
The section SHALL state that internal company data never goes to a public website, public search, or paste service, even when a web research agent is available.
A brief scaffolded without `--agent` SHALL NOT carry that data line.

#### Scenario: Brief with an agent
- **WHEN** firstmate scaffolds a brief with `--agent fm-coder`
- **THEN** the conventions section names `fm-coder` and tells the worker to work through it
- **AND** it carries the internal-data line

#### Scenario: Brief without an agent
- **WHEN** firstmate scaffolds a brief without `--agent`
- **THEN** the brief carries no internal-data line
