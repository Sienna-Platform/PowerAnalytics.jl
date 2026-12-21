const _PS_BAND_SU = (min = 0.2, max = 0.3)
const _PS_ANGLE_LIMITS = (min = -0.5, max = 0.5)

function _phase_shifter_system()
    sys = deepcopy(PSB.build_system(PSB.PSISystems, "modified_RTS_GMLC_DA_sys"))
    transformer = first(
        sort!(
            collect(PSY.get_components(PSY.TwoWindingTransformer, sys));
            by = PSY.get_name,
        ),
    )
    circuit = PSY.get_circuit(transformer)
    PSY.set_control_objective!(circuit, PSY.TransformerControlObjective.ACTIVE_POWER_FLOW)
    PSY.set_regulated_bus!(circuit, PSY.get_arc(transformer).to)
    PSY.set_phase_angle_limits!(circuit, _PS_ANGLE_LIMITS)
    PSY.set_tap_ratio_limits!(circuit, nothing)
    PSY.set_controlled_voltage_limits!(circuit, nothing)
    PSY.set_controlled_active_power_flow_limits!(
        circuit,
        (min = _PS_BAND_SU.min * PSY.u"SU", max = _PS_BAND_SU.max * PSY.u"SU"),
    )
    return sys, transformer
end

@testset "branch flows include the angle of a variable phase shifter" begin
    sys, shifter = _phase_shifter_system()
    controls = POM.DeviceModel(
        PSY.TwoWindingTransformer, POM.StaticBranch;
        attributes = Dict{String, Any}(POM.ENABLE_CONTROLS_KEY => true),
    )
    _, out = _solve_rts(
        sys, POM.NetworkModel(POM.PTDFNetworkModel),
        POM.DeviceModel(PSY.Line, POM.StaticBranch);
        transformer_model = controls,
    )
    angle =
        PA.read_key_wide(out, PA.VariableName("PhaseShifterAngle__TwoWindingTransformer"))
    column = PSY.get_name(shifter)
    @test any(!iszero, angle[!, column])

    entry = PA.ExpressionName("PTDFBranchFlow")
    base = get_data_vec(compute(calc_network_branch_flow, out, shifter))
    pom = get_data_vec(PA.read_component_output(out, entry, shifter))
    @test isapprox(base, pom; atol = 1e-4)

    for br in PSY.get_components(PSY.ACTransmission, sys)
        br === shifter && continue
        computed = get_data_vec(compute(calc_network_branch_flow, out, br))
        isempty(computed) && continue
        try
            stored = get_data_vec(PA.read_component_output(out, entry, br))
            @test isapprox(computed, stored; atol = 1e-4)
        catch e
            e isa NoOutputError || rethrow()
        end
    end
end
