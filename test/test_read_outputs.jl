test_ro_sys = PSB.build_system(PSB.PSITestSystems, "c_sys5")
const _RO_START = Dates.DateTime(2024, 1, 1)

function _ro_error_message(f)
    try
        f()
    catch e
        return sprint(showerror, e)
    end
    return ""
end

function _ro_labels(T)
    return sort!(String[PSY.get_name(c) for c in PSY.get_components(T, test_ro_sys)])
end

@testset "read_key_wide scales SU values and joins executions" begin
    out = load_outputs(write_synthetic_outputs(mktempdir(), test_ro_sys))
    df = PA.read_key_wide(out, PA.VariableName("ActivePowerVariable__ThermalStandard"))
    labels = _ro_labels(PSY.ThermalStandard)
    @test names(df) == [PA.DATETIME_COL; labels]
    @test nrow(df) == 4
    @test df[!, PA.DATETIME_COL] == [_RO_START + Dates.Hour(i) for i in 0:3]
    @test PA.realized_timestamps(out) == df[!, PA.DATETIME_COL]
    for (r, (e, h)) in enumerate([(1, 1), (1, 2), (2, 1), (2, 2)])
        for (c, label) in enumerate(labels)
            @test df[r, label] ==
                  _fixture_value("ActivePowerVariable", e, c, h) * FIXTURE_BASE_POWER
        end
    end
end

@testset "read_key_wide leaves NU values unchanged" begin
    out = load_outputs(write_synthetic_outputs(mktempdir(), test_ro_sys))
    df = PA.read_key_wide(
        out, PA.ExpressionName("ProductionCostExpression__ThermalStandard"),
    )
    label = first(_ro_labels(PSY.ThermalStandard))
    @test df[1, label] == _fixture_value("ProductionCostExpression", 1, 1, 1)
end

@testset "read_key_wide throws for CU data and names the dataset" begin
    out = load_outputs(write_synthetic_outputs(mktempdir(), test_ro_sys))
    key = PA.AuxVariableName("VoltageMagnitude__ACBus")
    @test_throws ArgumentError PA.read_key_wide(out, key)
    msg = _ro_error_message(() -> PA.read_key_wide(out, key))
    @test occursin("VoltageMagnitude__ACBus of kind Voltage", msg) &&
          occursin("model model", msg)
end

module RoOddKeys
import InfrastructureSystems as IS
struct OddVoltage <: IS.Optimization.VariableType end
IS.Optimization.output_unit_system(::Type{OddVoltage}) = IS.SU
IS.Optimization.quantity_kind(::Type{OddVoltage}) = "Voltage"
end

@testset "to_natural_units throws for an SU kind outside the table" begin
    odd = IS.dataset_descriptor(
        RoOddKeys.OddVoltage,
        PSY.ACBus,
        "",
        IS.OutputAxis[
            IS.TimeAxis(_RO_START, Dates.Millisecond(3600000), 2),
            IS.ComponentAxis([IS.ComponentAxisColumn("ACBus", true)], 1),
        ],
    )
    @test_throws ArgumentError PA.to_natural_units([1.0], odd, 100.0, "model")
    msg = _ro_error_message(() -> PA.to_natural_units([1.0], odd, 100.0, "model"))
    @test occursin("OddVoltage__ACBus of kind Voltage", msg)
end

@testset "read_key_wide throws when the interval exceeds the horizon" begin
    out = load_outputs(
        write_synthetic_outputs(mktempdir(), test_ro_sys; interval_steps = 5),
    )
    key = PA.VariableName("ActivePowerVariable__ThermalStandard")
    @test_throws ArgumentError PA.read_key_wide(out, key)
    msg = _ro_error_message(() -> PA.read_key_wide(out, key))
    @test occursin("model model", msg) && occursin("5 hours", lowercase(msg)) ||
          occursin("18000000 milliseconds", msg)
end

@testset "read_key_wide with one execution gives all horizon steps" begin
    out = load_outputs(write_synthetic_outputs(mktempdir(), test_ro_sys; executions = 1))
    df = PA.read_key_wide(out, PA.VariableName("ActivePowerVariable__ThermalStandard"))
    @test nrow(df) == 4
    @test df[!, PA.DATETIME_COL] == [_RO_START + Dates.Hour(i) for i in 0:3]
end

@testset "read_key_wide of a one-step model gives one row per execution" begin
    out = load_outputs(write_synthetic_outputs(mktempdir(), test_ro_sys; horizon = 1))
    df = PA.read_key_wide(out, PA.VariableName("ActivePowerVariable__ThermalStandard"))
    @test nrow(df) == 2
    @test df[!, PA.DATETIME_COL] == [_RO_START, _RO_START + Dates.Hour(2)]
    label = first(_ro_labels(PSY.ThermalStandard))
    @test df[2, label] ==
          _fixture_value("ActivePowerVariable", 2, 1, 1) * FIXTURE_BASE_POWER
end

@testset "read_key_wide of an emulation model gives the stored timestamps" begin
    out = load_outputs(
        write_synthetic_outputs(mktempdir(), test_ro_sys; model_type = "emulation"),
    )
    df = PA.read_key_wide(out, PA.VariableName("ActivePowerVariable__ThermalStandard"))
    @test nrow(df) == 4
    @test df[!, PA.DATETIME_COL] == [_RO_START + Dates.Hour(i) for i in 0:3]
    @test PA.realized_timestamps(out) == df[!, PA.DATETIME_COL]
    label = first(_ro_labels(PSY.ThermalStandard))
    @test df[3, label] ==
          _fixture_value("ActivePowerVariable", 1, 1, 3) * FIXTURE_BASE_POWER
end

@testset "read_key_wide keeps NaN of an unwritten execution" begin
    out = load_outputs(
        write_synthetic_outputs(mktempdir(), test_ro_sys; nan_execution = 2),
    )
    df = PA.read_key_wide(out, PA.VariableName("ActivePowerVariable__ThermalStandard"))
    label = first(_ro_labels(PSY.ThermalStandard))
    @test all(isnan, df[3:4, label])
    @test !any(iszero, df[3:4, label])
    @test !any(isnan, df[1:2, label])
end

@testset "read_key_wide filters by start_time and len" begin
    out = load_outputs(write_synthetic_outputs(mktempdir(), test_ro_sys))
    key = PA.VariableName("ActivePowerVariable__ThermalStandard")
    df = PA.read_key_wide(out, key; start_time = _RO_START + Dates.Hour(1), len = 2)
    @test df[!, PA.DATETIME_COL] == [_RO_START + Dates.Hour(1), _RO_START + Dates.Hour(2)]
    @test PA.realized_timestamps(out; len = 3) == [_RO_START + Dates.Hour(i) for i in 0:2]
end

@testset "read_component_output throws NoOutputError for a missing label" begin
    out = load_outputs(write_synthetic_outputs(mktempdir(), test_ro_sys))
    comp = first(PSY.get_components(PSY.ThermalStandard, test_ro_sys))
    df = PA.read_component_output(out, PA.VariableName("ActivePowerVariable"), comp)
    @test names(df) == [PA.DATETIME_COL, PSY.get_name(comp)]
    original = PSY.get_name(comp)
    PSY.set_name!(test_ro_sys, comp, "not_a_label")
    try
        @test_throws NoOutputError PA.read_component_output(
            out, PA.VariableName("ActivePowerVariable"), comp,
        )
        msg = _ro_error_message(
            () -> PA.read_component_output(
                out, PA.VariableName("ActivePowerVariable"), comp,
            ),
        )
        @test occursin("not_a_label", msg) && occursin("ActivePowerVariable", msg)
    finally
        PSY.set_name!(test_ro_sys, comp, original)
    end
end
