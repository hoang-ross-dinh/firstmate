## ADDED Requirements
### Requirement: Bus content limit (D39)
The bus SHALL accept any message body up to 64 KiB, including product code and customer data, except a credential or token.
The docs SHALL NOT state a rule that restricts product code or customer data in a message.
WHERE `transport=git`, the bus remote SHALL be a private company repository.
A receiver SHALL NOT execute a message body.
Check: `docs/remote-message-bus.md` and `docs/remote-message-bus-setup.md` state these rules and no other content rule.

#### Scenario: code in a body
- **GIVEN** a body that holds a source file and a customer record
- **WHEN** a home sends it and the body is under 64 KiB
- **THEN** the bus delivers it

#### Scenario: credential in a body
- **GIVEN** a body that holds a token-shaped string
- **WHEN** a home sends it
- **THEN** the credential guard refuses the send

#### Scenario: public git remote
- **GIVEN** a git transport whose bus remote is a public repository
- **WHEN** the operator reads the docs
- **THEN** the docs tell the operator the remote must be a private company repository
