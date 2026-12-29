# LogicDesign

LogicDesign defines portable logical design IR, SystemVerilog frontend contracts,
and power-intent semantics without depending on a database or execution engine.

## Responsibility

| LogicDesign owns | LogicDesign does not own |
|---|---|
| Canonical RTL/gate logical IR and pure validation | Synthesis, simulation, or formal execution |
| SystemVerilog parsing and elaboration into portable IR | DesignDatabase persistence |
| Power-domain, isolation, level-shift, and retention intent semantics | PDK/library discovery or physical implementation |
| Portable diagnostics and CLI inspection | Workspace orchestration, approval, or release policy |

`LogicEngine` executes transformations and analysis. The host-only
`LogicDesignDatabaseIntegration` persists exact RTL, gate, and power-intent facets.

## Public products

| Product | Role |
|---|---|
| `LogicIR` | Portable logical design values and validators |
| `LogicKernelCore`, `LogicDesignSerialization` | Portable kernel values and serialization |
| `SystemVerilogFrontend` | Parser and elaboration boundary |
| `PowerIntent` | Power-domain semantics |
| `LogicDesign` | Convenience composition |
| `logic-design` | Headless inspection CLI |

## Start here

```bash
swift build
swift run logic-design --help
```

## Documentation

- [Detailed domain and CLI reference](docs/reference.md)
- [Design](DESIGN.md)
- [Requirements](REQUIREMENTS.md)
- [Current work](REMAINING_TASKS.md)
