# Claude App Attest for R. Eto

The App Attest implementation and its session tests come from
[ClaudeForFoundationModels 0.2.3](https://github.com/anthropics/ClaudeForFoundationModels/tree/0262e1a766c461a4268dcec656eca95dd74cebf8).
Copyright 2026 Anthropic PBC. Distributed under the enclosed Apache License 2.0.

The upstream module keeps its authentication session internal and requires
iOS 27 for the entire application. This local Swift package builds just
the authentication files, HTTP transport and telemetry. The session and
transport have iOS 27 availability annotations so earlier systems can
still use the app with their own provider. The test target imports the
local module and includes only the required fixtures from Support.swift.

DirectClaude.swift is the R. Eto adapter. It sends the existing Messages
API payload through the SDK transport, keeping device credentials inside
this package. Run swift test in this directory after updating the SDK.
