# Write into `dir` an artifact with `executions` executions of the solved model of `source`, an
# artifact with one execution. Every execution holds the values of `source`, except those in
# `skipped`, which are marked `SKIPPED`. The interval equals the horizon, so every step is a
# realized value.
function _write_repeated_outputs(
    dir::AbstractString,
    source::AbstractString,
    executions::Int,
    skipped::Vector{Int},
)
    reader = IS.open_outputs_reader(source)
    doc = IS.get_document(reader)
    model = only(doc.models)
    exec = only(a for a in model.axes if a isa IS.ExecutionAxis)
    horizon = only(a for a in model.axes if a isa IS.HorizonAxis)
    interval = IS.get_resolution(horizon) * IS.axis_length(horizon)
    repeated = IS.ExecutionAxis(IS.get_initial_timestamp(exec), interval, executions)
    copied = IS.OutputsModel(;
        name = model.name,
        model_type = model.model_type,
        source_data_uuid = model.source_data_uuid,
        supports_realized_values_post_calculation = true,
        settings = model.settings,
        axes = IS.OutputAxis[a === exec ? repeated : a for a in model.axes],
        datasets = model.datasets,
        attachments = model.attachments,
    )
    axis_data = Dict(
        (model.name, IS.axis_name(a)) =>
            IS.read_axis_data(reader, model.name, IS.axis_name(a)) for
        a in model.axes if IS.takes_axis_data(a)
    )
    w = IS.open_outputs_writer(
        dir,
        IS.OutputsDocument(doc.kind, doc.producer, doc.systems, [copied]);
        axis_data = axis_data,
    )
    for bundle in values(doc.systems)
        cp(joinpath(source, bundle), joinpath(dir, bundle))
    end
    for p in 1:executions
        if p in skipped
            IS.mark_skipped!(w, model.name, p:p)
            continue
        end
        for d in model.datasets
            values, _ =
                IS.read_dataset(reader, model.name, IS.get_name(d); execution = 1)
            IS.write_execution!(w, model.name, IS.get_name(d), values, p)
        end
    end
    for attachment in model.attachments
        name = IS.get_name(attachment)
        IS.open_attachment(reader, model.name, name) do from
            IS.write_attachment!(w, model.name, name) do to
                for key in keys(from)
                    IS.HDF5.copy_object(from, key, to, key)
                end
                for (key, value) in IS.HDF5.attrs(from)
                    IS.HDF5.attrs(to)[key] = value
                end
            end
        end
    end
    write_status!(w, Val(:success))
    return dir
end

# Test that the value columns of `frame` hold those of `solved` in executions 1 and 3 of three,
# and `missing` in execution 2.
function _test_skipped_second(frame::DataFrame, solved::DataFrame)
    n = DataFrames.nrow(solved)
    @test names(frame) == names(solved)
    @test DataFrames.nrow(frame) == 3 * n
    for label in names(solved)[2:end]
        @test all(ismissing, frame[(n + 1):(2 * n), label])
        @test frame[1:n, label] ≈ solved[!, label] atol = 1e-9
        @test frame[(2 * n + 1):(3 * n), label] ≈ solved[!, label] atol = 1e-9
    end
    return
end

const _SKIP_LMP_PARTS = (:total, :energy, :congestion, :contingency)

skip_model, skip_dir = merge_gate_model()
skip_solved = load_outputs(skip_dir)
skip_out = load_outputs(_write_repeated_outputs(mktempdir(), skip_dir, 3, [2]))
skip_all_out = load_outputs(_write_repeated_outputs(mktempdir(), skip_dir, 2, [1, 2]))
skip_steps = DataFrames.nrow(read_lmp(skip_solved; component = :energy))

@testset "the prices of a skipped execution are missing" begin
    @test nonzero_dual_count(skip_model, POM.PostContingencyFlowRateConstraint) >= 1
    for part in _SKIP_LMP_PARTS
        _test_skipped_second(
            read_lmp(skip_out; component = part),
            read_lmp(skip_solved; component = part),
        )
    end
end

@testset "a price window beside a skipped execution holds no missing value" begin
    solved = read_lmp(skip_solved)
    window = read_lmp(skip_out; len = skip_steps)
    @test window[!, DATETIME_COL] == solved[!, DATETIME_COL]
    for bus in names(solved)[2:end]
        @test window[!, bus] ≈ solved[!, bus] atol = 1e-9
    end
end

@testset "the branch flows of a skipped execution are missing" begin
    _test_skipped_second(
        PA._branch_flow_frame(skip_out),
        PA._branch_flow_frame(skip_solved),
    )
    line = PSY.get_component(PSY.Line, IOM.get_system(skip_model), "1-6-i_1")
    for metric in (calc_network_branch_flow, calc_rating_violation)
        values = get_data_vec(compute(metric, skip_out, line))
        solved = get_data_vec(compute(metric, skip_solved, line))
        @test isequal(ismissing.(values), repeat([false, true, false]; inner = skip_steps))
        @test values[1:skip_steps] ≈ solved atol = 1e-9
    end
end

@testset "prices and flows with every execution skipped keep the value column type" begin
    line = PSY.get_component(PSY.Line, IOM.get_system(skip_model), "1-6-i_1")
    frames = [
        [read_lmp(skip_all_out; component = part) for part in _SKIP_LMP_PARTS];
        [
            compute(metric, skip_all_out, line) for
            metric in (calc_network_branch_flow, calc_rating_violation)
        ]
    ]
    for frame in frames
        @test DataFrames.nrow(frame) == 2 * skip_steps
        @test all(ismissing, frame[!, 2])
        @test eltype(frame[!, 2]) == Union{Missing, Float64}
    end
end

@testset "a fill value beside missing steps is still a pair without a row" begin
    frame = DataFrame(
        DATETIME_COL => [Dates.DateTime(2024), Dates.DateTime(2025)],
        "fill" => [NaN, missing],
        "row" => [0.0, missing],
    )
    source = PA._DualSource("model", "dataset")
    @test PA._is_fill(frame, 2)
    @test !PA._is_fill(frame, 3)
    @test_throws ArgumentError PA._row_duals(source, frame, 2)
    @test PA._row_duals(source, frame, 3) == [0.0, 0.0]
end
