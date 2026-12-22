# DATASET LISTS AND EXECUTION STARTS
"""
Return the sorted names of the datasets of `o` that keys of type `T` read, e.g.
`list_dataset_names(o, VariableName)`. A dataset without a `container` annotation is of no
key kind, so it is in no list.
"""
function list_dataset_names(o::LoadedOutputs, ::Type{T}) where {T <: AbstractNamedKey}
    datasets = IS.get_datasets(get_model(o))
    return sort!(String[IS.get_name(d) for d in datasets if _in_container(d, T)])
end

"""
Return the start time of each execution of a decision model, or the timestamps of the time
axis of an emulation model, where each row is one execution. Throw `ArgumentError` when the
model has neither an execution nor a time axis.
"""
function execution_timestamps(o::LoadedOutputs)::Vector{DateTime}
    if _has_model_axis(o, IS.ExecutionAxis)
        return IS.axis_timestamps(_model_axis(o, IS.ExecutionAxis))
    end
    if _has_model_axis(o, IS.TimeAxis)
        return IS.axis_timestamps(_model_axis(o, IS.TimeAxis))
    end
    throw(
        ArgumentError(
            "model $(get_model_name(o)) has neither a time nor an execution axis",
        ),
    )
end

# LONG FRAMES
# The long frame of the wide frame `wide` whose columns are the rows of one axis. An axis can
# have no rows; `stack` would then drop the column names, so that case builds its own columns.
function _long_frame(wide::DataFrame, rows::AbstractVector{<:AbstractString})
    if isempty(rows)
        return DataFrame(
            DATETIME_COL => DateTime[], "name" => String[], "value" => Float64[],
        )
    end
    return DataFrames.stack(
        wide,
        DataFrames.Not(DATETIME_COL);
        variable_name = :name,
        value_name = :value,
    )
end

# The long frame of the wide frame `wide` whose columns are the product of the rows of two
# axes, where `first_rows` varies fastest. `name` holds the rows of the earlier dataset axis,
# which is `second_rows`, so `name` and `name2` joined with `__` give the wide column name.
function _long_frame(
    wide::DataFrame,
    first_rows::AbstractVector{<:AbstractString},
    second_rows::AbstractVector{<:AbstractString},
)
    n, a, b = DataFrames.nrow(wide), length(first_rows), length(second_rows)
    return DataFrame(
        DATETIME_COL => repeat(wide[!, DATETIME_COL]; outer = a * b),
        "name" => repeat(second_rows; inner = n * a),
        "name2" => repeat(repeat(first_rows; inner = n); outer = b),
        "value" => _stacked_values(wide),
    )
end

# The value columns of `wide` as one vector, which is empty when `wide` has none.
function _stacked_values(wide::DataFrame)
    if DataFrames.ncol(wide) == 1
        return Float64[]
    end
    return reduce(vcat, eachcol(wide)[2:end])
end

# `rows` are the row names of the non-time axes, from `_column_rows`.
_format_frame(::Val{IS.TableFormat.WIDE}, wide::DataFrame, ::Tuple) = wide
_format_frame(::Val{IS.TableFormat.LONG}, wide::DataFrame, rows::Tuple) =
    _long_frame(wide, rows...)

# REALIZED READS
"""
Read the realized values of `key` from `o` in natural units, one value per time and row.
Executions join as the model declares, as in [`read_key_wide`](@ref PowerAnalytics.read_key_wide).

`table_format` is `IS.TableFormat.LONG` or `IS.TableFormat.WIDE`. A long frame has the
columns `$DATETIME_COL`, `name` and `value`, and also `name2` when the dataset has two
non-time axes. A wide frame has `$DATETIME_COL` and one column per row, the same frame as
[`read_realized_key_wide`](@ref). `start_time` and `len` keep the rows at or after
`start_time`, at most `len` time steps. A skipped execution reads as `missing`.
Throw `ArgumentError` when the executions do not join into one series; then use
[`read_executions`](@ref).
"""
function read_realized(
    o::LoadedOutputs,
    key::AbstractNamedKey;
    start_time::Union{Nothing, DateTime} = nothing,
    len::Union{Nothing, Int} = nothing,
    table_format::IS.TableFormat.Value = IS.TableFormat.LONG,
)::DataFrame
    wide = read_realized_key_wide(o, key; start_time = start_time, len = len)
    rows = _column_rows(o, _find_dataset(o, key))
    return _format_frame(Val(table_format), wide, rows)
end

"""
Read the realized values of each key of `keys` from `o`, by dataset name. The key words are
those of the read of one key.
"""
function read_realized(
    o::LoadedOutputs,
    keys::AbstractVector{<:AbstractNamedKey};
    kwargs...,
)::Dict{String, DataFrame}
    return Dict{String, DataFrame}(
        get_name(key) => read_realized(o, key; kwargs...) for key in keys
    )
end

# READS PER EXECUTION
_execution_position(::LoadedOutputs, ::Vector{DateTime}, ::Nothing) = 1

function _execution_position(
    o::LoadedOutputs,
    starts::Vector{DateTime},
    start_time::DateTime,
)
    position = searchsortedfirst(starts, start_time)
    if position > length(starts) || starts[position] != start_time
        throw(
            ArgumentError(
                "model $(get_model_name(o)): start_time $start_time is not an execution " *
                "start. The executions start from $(first(starts)) to $(last(starts))",
            ),
        )
    end
    return position
end

_execution_count(::LoadedOutputs, remaining::Int, ::Nothing) = remaining

function _execution_count(o::LoadedOutputs, remaining::Int, len::Int)
    if !(len in 1:remaining)
        throw(
            ArgumentError(
                "model $(get_model_name(o)): len = $len is not in 1:$remaining, the " *
                "number of executions from the first one read",
            ),
        )
    end
    return len
end

# The positions of the `len` executions from `start_time`.
function _select_executions(o::LoadedOutputs, starts::Vector{DateTime}, start_time, len)
    position = _execution_position(o, starts, start_time)
    count = _execution_count(o, length(starts) - position + 1, len)
    return position:(position + count - 1)
end

# Returns (starts of the selected executions, offset of each step from its execution start,
# array over (step, column, execution)). A method per set of time axes, as `_read_time_layout`.
function _read_execution_layout(
    time_axes::Tuple{IS.HorizonAxis, IS.ExecutionAxis},
    time_pos, other_pos, o, d, start_time, len,
)
    horizon, exec = time_axes
    starts = IS.axis_timestamps(exec)
    executions = _select_executions(o, starts, start_time, len)
    arr = _merge_middle(
        _read_executions(o, d, executions), [time_pos[1]; other_pos; time_pos[2]],
    )
    offsets = [(h - 1) * IS.get_resolution(horizon) for h in axes(arr, 1)]
    return starts[executions], offsets, arr
end

function _read_execution_layout(
    time_axes::Tuple{IS.ExecutionAxis},
    time_pos, other_pos, o, d, start_time, len,
)
    starts = IS.axis_timestamps(only(time_axes))
    executions = _select_executions(o, starts, start_time, len)
    arr = _merge_leading(_read_executions(o, d, executions), [other_pos; time_pos])
    return starts[executions], [Dates.Millisecond(0)], reshape(arr, 1, size(arr)...)
end

function _read_execution_layout(
    ::Tuple{IS.TimeAxis},
    time_pos, other_pos, o, d, start_time, len,
)
    throw(
        ArgumentError(
            "model $(get_model_name(o)): dataset $(IS.get_name(d)) has a time axis and no " *
            "executions. Read it with read_realized.",
        ),
    )
end

function _read_execution_layout(time_axes, time_pos, other_pos, o, d, start_time, len)
    return _throw_time_axes(o, d, time_axes)
end

# Function barrier: `arr` and `format` are concrete here.
function _execution_frames(
    o::LoadedOutputs,
    d::IS.OutputDataset,
    starts::Vector{DateTime},
    offsets::Vector{<:Dates.Period},
    arr::AbstractArray{<:Any, 3},
    format::Val,
)
    rows = _column_rows(o, d)
    labels = _column_names(rows...)
    frames = SortedDict{DateTime, DataFrame}()
    for (e, start) in enumerate(starts)
        columns = [arr[:, c, e] for c in axes(arr, 2)]
        wide = _build_frame(o, d, start .+ offsets, columns, labels)
        frames[start] = _format_frame(format, wide, rows)
    end
    return frames
end

"""
Read the values of `key` from `o` in natural units for each execution, over its full horizon,
by execution start. Executions that overlap, or that do not join into one series, are read
as they were written.

`start_time` is the start of the first execution to read and `len` is the number of
executions; by default the read covers all of them. `table_format` and the columns of each
frame are those of [`read_realized`](@ref). A skipped execution reads as `missing`. The
frames are not cached. Throw `ArgumentError` when `start_time` is not an execution start,
when fewer than `len` executions remain, or when the model is an emulation model, which
[`read_realized`](@ref) reads.
"""
function read_executions(
    o::LoadedOutputs,
    key::AbstractNamedKey;
    start_time::Union{Nothing, DateTime} = nothing,
    len::Union{Nothing, Int} = nothing,
    table_format::IS.TableFormat.Value = IS.TableFormat.LONG,
)::SortedDict{DateTime, DataFrame}
    d = _find_dataset(o, key)
    dataset_axes = reverse(IS.get_dataset_axes(get_model(o), d))
    time_pos, other_pos = _axis_positions(o, d, dataset_axes)
    starts, offsets, arr = _read_execution_layout(
        Tuple(dataset_axes[time_pos]), time_pos, other_pos, o, d, start_time, len,
    )
    return _execution_frames(o, d, starts, offsets, arr, Val(table_format))
end

# OUTPUT TABLES
function _check_table(o::LoadedOutputs, table_name::AbstractString)
    tables = String[IS.get_name(t) for t in IS.get_tables(get_model(o))]
    if !(table_name in tables)
        throw(
            NoOutputError(
                "model $(get_model_name(o)) has no table $table_name. Its tables are " *
                join(tables, ", "),
            ),
        )
    end
    return
end

"""
Read the table `table_name` of `o`, such as `optimizer_stats`, with its columns in declared
order and its values as stored, with no unit conversion. A row that was never written reads
as `missing` in every column when `o` was loaded with `ignore_status = true`, and otherwise
throws `ArgumentError`. Throw `NoOutputError` when the model has no table of that name.
"""
function read_output_table(o::LoadedOutputs, table_name::AbstractString)::DataFrame
    _check_table(o, table_name)
    reader, model = get_reader(o), get_model_name(o)
    # The status comes first, as in `_read_executions`.
    statuses = IS.read_table_status(reader, model, table_name)
    frame = DataFrame(IS.read_table(reader, model, table_name; require_written = false))
    absent = findall(!=(IS.PartStatus.WRITTEN), statuses)
    if isempty(absent)
        return frame
    end
    if !_get_ignore_status(o)
        listing = join(("row $r is $(statuses[r])" for r in absent), ", ")
        throw(
            ArgumentError(
                "model $model: table $table_name has rows that are not WRITTEN: " *
                "$listing. Load with ignore_status = true to read them as missing.",
            ),
        )
    end
    for name in names(frame)
        frame[!, name] = _with_missing(frame[!, name], absent)
    end
    return frame
end
