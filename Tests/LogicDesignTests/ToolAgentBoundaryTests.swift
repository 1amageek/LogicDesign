import CircuiteFoundation
import Foundation
import LogicDesign
import LogicDesignSerialization
import LogicIR
import PowerIntent
import Testing

/// Verifies that diagnostics report facts and correct only supplied input.
@Suite("Tool and agent boundary")
struct ToolAgentBoundaryTests {
    private struct UnknownProviderFailure: Error, SystemVerilogSourceProviding, PowerIntentSourceProviding {
        func load(_ input: LogicArtifactInput) throws -> SystemVerilogSourceUnit { throw self }
        func load(_ input: LogicArtifactInput, format: PowerIntentFormat) throws -> PowerIntentSourceUnit { throw self }
    }

    /// One malformed or unsupported source and the only correction it may name.
    struct SourceCase: Sendable, CustomTestStringConvertible {
        let source: String
        let code: String
        let action: String
        var testDescription: String { "\(code) \(action)" }
    }

    static let sourceCases: [SourceCase] = [
        .init(source: "interface bus; endinterface", code: "SV_PARSE_EXPECTED_MODULE", action: "provide_module_declaration"),
        .init(source: "module top; class c; endmodule", code: "SV_UNSUPPORTED_SEMANTICS", action: "use_supported_rtl_construct"),
        .init(source: "module top; 42; endmodule", code: "SV_PARSE_UNSUPPORTED_ITEM", action: "use_supported_module_item"),
        .init(source: "module top(input logic a);", code: "SV_PARSE_ENDMODULE_MISSING", action: "add_endmodule"),
        .init(source: "`pragma once\nmodule top; endmodule", code: "SV_UNSUPPORTED_DIRECTIVE", action: "use_supported_compiler_directive"),
        .init(source: "`endif\nmodule top; endmodule", code: "SV_CONDITIONAL_UNMATCHED", action: "balance_conditional_directives"),
        .init(source: "`ifdef A\nmodule top; endmodule", code: "SV_CONDITIONAL_UNTERMINATED", action: "add_endif"),
        .init(source: "module top(output logic y); assign y = `MISSING; endmodule", code: "SV_MACRO_UNRESOLVED", action: "define_macro"),
        .init(
            source: "module top(input logic c, output logic y); always_comb begin c + y; end endmodule",
            code: "SV_PARSE_STATEMENT_UNSUPPORTED",
            action: "use_supported_procedural_statement"
        ),
        .init(
            source: "module top(input logic n); generate for (genvar i = 0; i < n; i++) begin : g end endgenerate endmodule",
            code: "SV_GENERATE_NON_CONSTANT",
            action: "correct_generate_loop_header"
        ),
        .init(source: "module top(output logic y); assign y = missing; endmodule", code: "LOGIC_REFERENCE_UNRESOLVED", action: "correct_reference"),
    ]

    @Test("a malformed source names exactly its one correction", arguments: sourceCases)
    func malformedSource(_ sourceCase: SourceCase) async throws {
        let result = try await elaborate(sourceCase.source)

        #expect(result.status != .completed)
        let matching = result.logicDiagnostics.filter { $0.code == sourceCase.code }
        #expect(!matching.isEmpty)
        #expect(matching.allSatisfy { $0.suggestedActions == [sourceCase.action] })
        #expect(result.logicDiagnostics.allSatisfy { $0.suggestedActions.count <= 1 })
        try expectNoProposal(in: result)
    }

    @Test("an unresolved top names the top reference")
    func unresolvedTop() {
        let result = LogicDesignValidator().validate(RTLDesign(topModuleName: "absent", modules: []))
        #expect(actions(of: "LOGIC_TOP_UNRESOLVED", in: result.diagnostics) == [["select_existing_top"]])
    }

    @Test("cancelled runs report the cancellation without an action")
    func cancellation() async throws {
        let request = try powerRequest(sources: [])
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return (
                try await elaborate("module top; endmodule"),
                try await PowerIntentParsingEngine().execute(request)
            )
        }
        let (elaboration, power) = try await task.value

        #expect(elaboration.status == .cancelled)
        #expect(actions(of: "SV_EXECUTION_CANCELLED", in: elaboration.logicDiagnostics) == [[]])
        #expect(power.status == .cancelled)
        #expect(actions(of: "POWER_EXECUTION_CANCELLED", in: power.logicDiagnostics) == [[]])
        try expectNoProposal(in: elaboration)
        try expectNoProposal(in: power)
    }

    @Test("an artifact failure names a correction only when the input is at fault")
    func artifactFailures() async throws {
        let input = try LogicArtifactInput(path: "absent.sv", kind: .rtl, format: .systemVerilog)
        let request = LogicElaborationRequest(runID: "run", inputs: [input], topDesignName: "top")
        let missing = try await LogicElaboratingEngine(
            sourceProvider: InMemorySystemVerilogSourceProvider(sources: [:])
        ).execute(request)
        #expect(actions(of: "SV_SOURCE_LOAD_FAILED", in: missing.logicDiagnostics) == [["provide_readable_input_artifact"]])

        let unknown = try await LogicElaboratingEngine(sourceProvider: UnknownProviderFailure()).execute(request)
        #expect(unknown.status == .failed)
        #expect(actions(of: "SV_SOURCE_LOAD_FAILED", in: unknown.logicDiagnostics) == [[]])

        let powerInput = try LogicArtifactInput(path: "absent.upf", kind: .powerIntent, format: .text)
        let powerRequest = try powerRequest(inputs: [powerInput], sources: [])
        let missingPower = try await PowerIntentParsingEngine(
            sourceProvider: InMemoryPowerIntentSourceProvider(sources: [:])
        ).execute(powerRequest)
        #expect(actions(of: "POWER_SOURCE_LOAD_FAILED", in: missingPower.logicDiagnostics) == [["provide_readable_input_artifact"]])
        let unknownPower = try await PowerIntentParsingEngine(sourceProvider: UnknownProviderFailure()).execute(powerRequest)
        #expect(actions(of: "POWER_SOURCE_LOAD_FAILED", in: unknownPower.logicDiagnostics) == [[]])
    }

    @Test("each include failure names its own correction")
    func includeFailures() async throws {
        let cases: [(source: String, code: String, action: String)] = [
            ("`include defs\nmodule top; endmodule", "SV_INCLUDE_MALFORMED", "correct_include_directive"),
            ("`include \"absent.svh\"\nmodule top; endmodule", "SV_INCLUDE_MISSING", "provide_readable_include"),
            ("`include \"top.sv\"\nmodule top; endmodule", "SV_INCLUDE_CYCLE", "remove_include_cycle"),
        ]
        for item in cases {
            let result = try await elaborate(item.source)
            #expect(result.status == .failed)
            #expect(actions(of: item.code, in: result.logicDiagnostics) == [[item.action]])
        }
    }

    @Test("an unsupported request schema reports the supported version")
    func requestSchema() async throws {
        var request = LogicElaborationRequest(runID: "run", inputs: [], topDesignName: "top")
        request.schemaVersion = 99
        let result = try await LogicElaboratingEngine().execute(request)

        let diagnostic = try #require(result.logicDiagnostics.first { $0.code == "LOGIC_REQUEST_SCHEMA_UNSUPPORTED" })
        #expect(diagnostic.entity == "99")
        #expect(diagnostic.message.contains("supported version is \(LogicElaborationRequest.currentSchemaVersion)"))
        #expect(diagnostic.suggestedActions == ["use_supported_request_schema"])
        #expect(actions(of: "LOGIC_REQUEST_INPUT_MISSING", in: result.logicDiagnostics) == [["provide_input_artifact"]])
    }

    @Test("inconsistent gate connectivity names the malformed record")
    func gateConnectivity() {
        let input = GatePin(id: "pin-1", name: "A", direction: .input, netID: "net-1")
        let dangling = GatePin(id: "pin-2", name: "Y", direction: .output, netID: "absent")
        let cell = GateCell(id: "cell-1", type: "INV", instanceName: "u1", pins: [input, dangling])
        let net = GateNet(id: "net-1", name: "n1", driverPinIDs: ["pin-1", "pin-9"], loadPinIDs: ["pin-1"])
        let module = GateModule(id: "module-1", name: "top", cells: [cell], nets: [net])
        let diagnostics = LogicDesignValidator().validate(GateDesign(topModuleName: "top", modules: [module])).diagnostics

        #expect(actions(of: "GATE_DRIVER_LOAD_OVERLAP", in: diagnostics) == [["correct_net_connectivity"]])
        #expect(actions(of: "GATE_NET_DIRECTION_MISMATCH", in: diagnostics) == [["correct_net_connectivity"]])
        #expect(actions(of: "GATE_NET_PIN_UNRESOLVED", in: diagnostics) == [["correct_net_pin_reference"]])
        #expect(actions(of: "GATE_NET_UNRESOLVED", in: diagnostics) == [["correct_pin_connection"]])
    }

    @Test("an unsupported dataflow operation does not ask for new tool semantics")
    func dataflowOperation() throws {
        let kind = try #require(LogicDataflowOperationKind(rawValue: "unlisted_operation"))
        let node = LogicDataflowNode(
            name: "n.1",
            type: .bits(width: 1),
            operation: LogicDataflowOperation(kind: kind)
        )
        let function = LogicDataflowFunction(
            name: "f", parameters: [], returnType: .bits(width: 1), nodes: [node], returnValue: "n.1"
        )
        let result = LogicDataflowValidator().validate(
            LogicDataflowDesign(packageName: "p", topEntityName: "f", functions: [function])
        )
        #expect(actions(of: "DATAFLOW_OPERATION_UNSUPPORTED", in: result.diagnostics) == [["use_supported_operation"]])
    }

    @Test("power intent names the refused command and the undefined reference")
    func powerIntent() async throws {
        let source = PowerIntentSourceUnit(
            path: "power.upf",
            source: """
            create_power_domain PD_A -elements {top} -supply_set SS_ABSENT
            set_isolation iso_a -domain PD_ABSENT -clamp_value 0 -isolation_signal iso
            unlisted_command PD_A
            """,
            format: .upf
        )
        let result = try await PowerIntentParsingEngine().execute(powerRequest(sources: [source]))

        #expect(result.status == .blocked)
        #expect(actions(of: "POWER_UNSUPPORTED_COMMAND", in: result.logicDiagnostics) == [["use_supported_power_intent_command"]])
        #expect(actions(of: "POWER_SUPPLY_SET_UNRESOLVED", in: result.logicDiagnostics) == [["correct_supply_reference"]])
        #expect(actions(of: "POWER_ISOLATION_DOMAIN_UNRESOLVED", in: result.logicDiagnostics) == [["correct_isolation_domain"]])
        try expectNoProposal(in: result)
    }

    private func elaborate(_ source: String) async throws -> LogicElaborationResult {
        try await LogicElaboratingEngine(
            sourceProvider: InMemorySystemVerilogSourceProvider(sources: [:])
        ).execute(LogicElaborationRequest(
            runID: "run-boundary",
            inputs: [],
            topDesignName: "top",
            sources: [SystemVerilogSourceUnit(path: "top.sv", source: source)]
        ))
    }

    private func powerRequest(
        inputs: [LogicArtifactInput] = [],
        sources: [PowerIntentSourceUnit]
    ) throws -> PowerIntentParsingRequest {
        PowerIntentParsingRequest(
            runID: "run-boundary",
            inputs: inputs,
            design: LogicDesignReference(
                artifact: try ArtifactReference(
                    digest: ContentDigest(algorithm: .sha256, hexadecimalValue: String(repeating: "3", count: 64)),
                    byteCount: 128,
                    descriptor: ArtifactDescriptor(role: .input, kind: .rtl, format: .json)
                ),
                topDesignName: "top",
                designDigest: "design-digest"
            ),
            sources: sources
        )
    }

    private func actions(of code: String, in diagnostics: [LogicDiagnostic]) -> [[String]] {
        diagnostics.filter { $0.code == code }.map(\.suggestedActions)
    }

    /// Checks the encoded form, which is what a caller of the CLI receives.
    private func expectNoProposal<Value: Encodable>(in value: Value) throws {
        let json = String(decoding: try JSONEncoder().encode(value), as: UTF8.self)
        #expect(json.contains("\"code\""))
        for proposal in [
            "nextActions", "repair", "recommend", "candidate", "use_external", "use_explicit_instances",
            "resume_run", "retry", "select_compatible_engine", "preprocess_before_logic_design",
        ] {
            #expect(!json.contains(proposal), "Encoded output contains \(proposal)")
        }
    }
}
