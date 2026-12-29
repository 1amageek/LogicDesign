# LogicDesign Specification

This file owns the boundary between LogicDesign and its caller. Functional
requirements remain in [REQUIREMENTS.md](REQUIREMENTS.md), callable contracts in
[INTERFACES.md](INTERFACES.md) and module design in [DESIGN.md](DESIGN.md).

## Tool and agent responsibility

LogicDesign parses, elaborates, validates and serializes a supplied digital design.
Its caller, an agent or a person, writes the design and decides what to change, which
tool to use and whether to run again. LogicDesign must remain fully useful to a
developer when no agent exists.

| Subject | Caller decides | LogicDesign returns |
|---|---|---|
| Source | RTL, gate netlist, dataflow design, power intent, top design name | The canonical design for exactly that input, or a typed failure |
| Support | How to express a construct outside the supported subset, and with which tool | The refused construct, its location and a `blocked` status |
| Failure | Hypothesis, next change and whether to run again | Stable code, severity, entity, location and message |
| Correlation | Reference manifest and case | Matched or the exact mismatches |

### Failure facts

A diagnostic states what was observed: the violated rule, the entity, the source
location and, for a refused request schema, both the supplied and the supported
version. Neither a field nor message text may propose a design change, a circuit or
clocking structure, another tool, a retry or a resumption.

`suggestedActions` is limited to correcting input that violates its own contract:
syntax, a missing or malformed field, an undefined reference, a missing or unreadable
source, or an unsupported construct, directive, command or schema. A diagnostic names
at most one correction, for the one defect it reports. It never lists alternatives,
because choosing between them is the caller's decision. It is empty for cancellation
and for a failure that is not a defect of the supplied input, including an error of
unknown origin thrown by an injected source provider.

### Capability report

`logic-design capabilities` lists only what this package executes, the constructs it
refuses and the evidence it produces. `externalDecisions` names decisions the package
does not make; it is a statement of absence, not an operation or an output.

### Acceptance

| Owner | Verification |
|---|---|
| Source frontend and engine | `ToolAgentBoundaryTests`: every malformed-source case yields its code with exactly the one named correction, through the public engine |
| Cancellation and provider failures | `ToolAgentBoundaryTests`: cancelled runs and failures of unknown origin carry no action; an unreadable input or include names its correction |
| Request, gate, dataflow and power intent validation | `ToolAgentBoundaryTests`: each violated contract names one correction and an unsupported schema reports the supported version |
| Encoded output | `ToolAgentBoundaryTests`: encoded results contain no proposal key and no removed action |
| Capability report | `CapabilityReportTests` compares the complete report with the retained fixture |
