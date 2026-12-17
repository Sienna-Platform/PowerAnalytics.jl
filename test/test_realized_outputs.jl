test_rz_sys = PSB.build_system(PSB.PSITestSystems, "c_sys5")
const _RZ_KEY = PA.VariableName("ActivePowerVariable__ThermalStandard")

_rz_hours(hours) = [FIXTURE_START + Dates.Hour(i) for i in hours]

"Expected wide frame of `ActivePowerVariable` for the `(execution, step)` pairs of each row."
function _rz_expected(timestamps, cells)
    df = DataFrame(PA.DATETIME_COL => timestamps)
    for (c, label) in enumerate(_fixture_labels(test_rz_sys, PSY.ThermalStandard))
        df[!, label] = [
            _fixture_value("ActivePowerVariable", e, c, h) * FIXTURE_BASE_POWER for
            (e, h) in cells
        ]
    end
    return df
end

@testset "realized_timestamps gives the time axis of an emulation model" begin
    out = load_outputs(
        write_synthetic_outputs(mktempdir(), test_rz_sys; model_type = "emulation"),
    )
    @test PA.realized_timestamps(out) == _rz_hours(0:3)
end

@testset "read_realized_key_wide matches read_key_wide for an emulation model" begin
    out = load_outputs(
        write_synthetic_outputs(mktempdir(), test_rz_sys; model_type = "emulation"),
    )
    expected = _rz_expected(_rz_hours(0:3), [(1, h) for h in 1:4])
    @test PA.read_key_wide(out, _RZ_KEY) == expected
    @test PA.read_realized_key_wide(out, _RZ_KEY) == expected
end

@testset "read_realized_key_wide keeps every step of a single decision execution" begin
    out = load_outputs(
        write_synthetic_outputs(mktempdir(), test_rz_sys; executions = 1, horizon = 4),
    )
    @test PA.realized_timestamps(out) == _rz_hours(0:3)
    @test PA.read_realized_key_wide(out, _RZ_KEY) ==
          _rz_expected(_rz_hours(0:3), [(1, h) for h in 1:4])
end

@testset "read_realized_key_wide joins overlapping decision executions" begin
    # Interval 2 h, horizon 4 h: keep the first two steps of each execution.
    out = load_outputs(
        write_synthetic_outputs(
            mktempdir(), test_rz_sys; executions = 3, horizon = 4, interval_steps = 2,
        ),
    )
    cells = [(1, 1), (1, 2), (2, 1), (2, 2), (3, 1), (3, 2)]
    @test PA.realized_timestamps(out) == _rz_hours(0:5)
    @test PA.read_realized_key_wide(out, _RZ_KEY) == _rz_expected(_rz_hours(0:5), cells)
end

@testset "read_realized_key_wide restricts rows to start_time and len" begin
    out = load_outputs(
        write_synthetic_outputs(mktempdir(), test_rz_sys; executions = 3, horizon = 4),
    )
    start_time = FIXTURE_START + Dates.Hour(1)
    @test PA.realized_timestamps(out; start_time = start_time, len = 2) == _rz_hours(1:2)
    @test PA.read_realized_key_wide(out, _RZ_KEY; start_time = start_time, len = 2) ==
          _rz_expected(_rz_hours(1:2), [(1, 2), (2, 1)])
end

function _rz_replace_model!(out; axes, datasets)
    models = IS.get_models(IS.get_document(PA.get_reader(out)))
    m = only(models)
    models[1] = IS.OutputsModel(;
        name = IS.get_name(m),
        model_type = IS.get_model_type(m),
        source_data_uuid = IS.get_source_data_uuid(m),
        supports_realized_values_post_calculation =
        IS.get_supports_realized_values_post_calculation(m),
        settings = IS.get_settings(m),
        axes = axes,
        datasets = datasets,
    )
    return
end

@testset "realized_timestamps reads the model axes, not the datasets" begin
    out = load_outputs(
        write_synthetic_outputs(mktempdir(), test_rz_sys; model_type = "emulation"),
    )
    _rz_replace_model!(
        out; axes = IS.get_axes(PA.get_model(out)), datasets = IS.OutputDataset[],
    )
    @test PA.realized_timestamps(out) == _rz_hours(0:3)
end

@testset "realized_timestamps throws for a model with no time or execution axis" begin
    out = load_outputs(
        write_synthetic_outputs(mktempdir(), test_rz_sys; model_type = "emulation"),
    )
    kept = filter(
        a -> IS.axis_name(a) != IS.axis_name(IS.TimeAxis),
        IS.get_axes(PA.get_model(out)),
    )
    _rz_replace_model!(out; axes = kept, datasets = IS.OutputDataset[])
    @test_throws ArgumentError PA.realized_timestamps(out)
    msg = _error_message(() -> PA.realized_timestamps(out))
    @test occursin("model model has neither a time nor an execution axis", msg)
end

@testset "read_realized_key_wide checks the container annotation" begin
    out = load_outputs(write_synthetic_outputs(mktempdir(), test_rz_sys))
    key = PA.ExpressionName("ActivePowerVariable__ThermalStandard")
    @test_throws ArgumentError PA.read_realized_key_wide(out, key)
    msg = _error_message(() -> PA.read_realized_key_wide(out, key))
    @test occursin("container variables", msg) && occursin("container expressions", msg)
end
