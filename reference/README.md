# Reference implementations

This fork (`Unireader/swift-acp`) no longer vendors the reference repositories as git
submodules. SwiftPM checks out a dependency's submodules recursively, so every consumer
of this package used to download six unrelated repositories while resolving packages.

Consult the upstream repositories directly instead. The commit column is the revision
the upstream `wiedymi/swift-acp` pinned when the submodules were removed (upstream
commit `9498537`, "Fix ACP subprocess message handling"); the wire models in this
package were last aligned against these revisions.

| Repository | Purpose | Pinned commit |
|---|---|---|
| [agentclientprotocol/agent-client-protocol](https://github.com/agentclientprotocol/agent-client-protocol) | Protocol specification and JSON schema | [`6c09e09`](https://github.com/agentclientprotocol/agent-client-protocol/tree/6c09e092e82b6fef718684709fa88df60a38c886) |
| [agentclientprotocol/rust-sdk](https://github.com/agentclientprotocol/rust-sdk) | Official Rust SDK (primary reference implementation) | [`a9affa6`](https://github.com/agentclientprotocol/rust-sdk/tree/a9affa6136f90ade4279c1a4a92a2fcd10ee2053) |
| [agentclientprotocol/typescript-sdk](https://github.com/agentclientprotocol/typescript-sdk) | Official TypeScript SDK | [`fa8b5bd`](https://github.com/agentclientprotocol/typescript-sdk/tree/fa8b5bd426fec07a85203d6a6e4b83d173243cf1) |
| [agentclientprotocol/python-sdk](https://github.com/agentclientprotocol/python-sdk) | Official Python SDK | [`fe643ab`](https://github.com/agentclientprotocol/python-sdk/tree/fe643ab0e3be122e64e78416fef8e071dc8463e8) |
| [agentclientprotocol/kotlin-sdk](https://github.com/agentclientprotocol/kotlin-sdk) | Official Kotlin SDK (this package started as a Swift port of it) | [`2d813ca`](https://github.com/agentclientprotocol/kotlin-sdk/tree/2d813cabaf057f31cfab759eaf2ccca0099e7441) |
| [agentclientprotocol/registry](https://github.com/agentclientprotocol/registry) | Agent registry specification (used by `ACPRegistry`) | [`60b4542`](https://github.com/agentclientprotocol/registry/tree/60b454231f98d3cdfdc8c17fb35510c5e3378ab8) |

Documentation site: <https://agentclientprotocol.com/>

`PARSING_LOGIC_COMPARISON.md` in this directory is a plain file and is kept as-is.

To work against a local copy, clone the repository you need somewhere outside this
package (for example `git clone https://github.com/agentclientprotocol/rust-sdk.git`),
and update the pinned commit above when you re-align the wire models.
