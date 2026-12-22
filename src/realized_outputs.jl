# REALIZED OUTPUTS
function _has_model_axis(o::LoadedOutputs, ::Type{T}) where {T <: IS.OutputAxis}
    return any(a -> IS.axis_name(a) == IS.axis_name(T), IS.get_axes(get_model(o)))
end

function _model_axis(o::LoadedOutputs, ::Type{T}) where {T <: IS.OutputAxis}
    return IS.get_axis(get_reader(o), get_model_name(o), IS.axis_name(T))
end

function _model_timestamps(o::LoadedOutputs)
    if _has_model_axis(o, IS.TimeAxis)
        return IS.axis_timestamps(_model_axis(o, IS.TimeAxis))
    end
    if !_has_model_axis(o, IS.ExecutionAxis)
        throw(
            ArgumentError(
                "model $(get_model_name(o)) has neither a time nor an execution axis",
            ),
        )
    end
    exec = _model_axis(o, IS.ExecutionAxis)
    if !_has_model_axis(o, IS.HorizonAxis)
        return IS.axis_timestamps(exec)
    end
    horizon = _model_axis(o, IS.HorizonAxis)
    n = _steps_per_execution(exec, horizon, o, "the model")
    return _joined_timestamps(IS.axis_timestamps(exec), horizon, n)
end

"""
Return the timestamps of the wide frames of `o`, taken from the axes of its model. A decision
model joins its execution and horizon axes, and an emulation model gives its time axis.
Throw `ArgumentError` when the model has neither a time nor an execution axis, or when its
executions do not join into one series.
"""
function realized_timestamps(
    o::LoadedOutputs;
    start_time::Union{Nothing, DateTime} = nothing,
    len::Union{Int, Nothing} = nothing,
)
    ts = _model_timestamps(o)
    return ts[_window(ts, start_time, len)]
end

"""
Read a key wide, then restrict the rows to [`realized_timestamps`](@ref).

`key` is any named key `read_key_wide` accepts.

Returns the same wide shape `read_key_wide` returns: a `$DATETIME_COL` column plus one
column per component.
"""
function read_realized_key_wide(
    outputs::LoadedOutputs,
    key::AbstractNamedKey;
    start_time::Union{Nothing, DateTime} = nothing,
    len::Union{Int, Nothing} = nothing,
)
    df = _wide_frame(outputs, _find_dataset(outputs, key), start_time, len)
    realized = realized_timestamps(outputs; start_time = start_time, len = len)
    if df[!, DATETIME_COL] == realized
        return copy(df)
    end
    return filter(DATETIME_COL => in(Set(realized)), df)
end

# TIME WINDOWS
function _realized_step(timestamps::AbstractVector{DateTime})
    if length(timestamps) < 2
        throw(
            ArgumentError(
                "a horizon given as a period needs at least two realized timestamps",
            ),
        )
    end
    return timestamps[2] - timestamps[1]
end

_horizon_len(::IS.Outputs, ::Nothing) = nothing
_horizon_len(::IS.Outputs, horizon::Integer) = Int(horizon)

function _horizon_len(::IS.Outputs, horizon::Bool)
    throw(ArgumentError("horizon $horizon is a `Bool`; use an integer or a `Dates.Period`"))
end

function _horizon_len(outputs::IS.Outputs, horizon::Dates.FixedPeriod)
    step = _realized_step(realized_timestamps(outputs))
    steps = horizon / step
    if !isinteger(steps)
        throw(
            ArgumentError(
                "horizon $horizon is not a whole multiple of the outputs time step " *
                "$(Dates.canonicalize(step))",
            ),
        )
    end
    return Int(steps)
end

# `Dates.Month` and `Dates.Year` have no fixed length
function _horizon_len(::IS.Outputs, horizon::Dates.Period)
    throw(
        ArgumentError(
            "horizon $horizon has no fixed duration; use a fixed period such as " *
            "`Dates.Hour` or `Dates.Day`, or an integer number of time steps",
        ),
    )
end

_first_given(::Symbol, ::Nothing, ::Symbol, ::Nothing) = nothing
_first_given(::Symbol, value, ::Symbol, ::Nothing) = value
_first_given(::Symbol, ::Nothing, ::Symbol, value) = value
function _first_given(name::Symbol, ::Any, other_name::Symbol, ::Any)
    throw(ArgumentError("pass only one of `$name` and `$other_name`"))
end

"""
Resolve the time window key words of [`compute`](@ref) into the `start_time` (a `DateTime`)
and the `len` (a number of time steps) that the evaluation function of a `Metric` receives.

Give `initial_time` or `start_time`, and `horizon` or `len`. Do not give both names of a
pair. A `horizon` is an integer number of time steps or a fixed `Dates.Period`. Throw an
`ArgumentError` when a window given as `initial_time` or `horizon` does not lie within
[`realized_timestamps`](@ref) of `outputs`. A window given as `start_time` and `len` is not
checked.
"""
function resolve_time_window(
    outputs::IS.Outputs;
    initial_time::Union{Nothing, DateTime} = nothing,
    horizon::Union{Nothing, Integer, Dates.Period} = nothing,
    start_time::Union{Nothing, DateTime} = nothing,
    len::Union{Nothing, Integer} = nothing,
)
    start = _first_given(:initial_time, initial_time, :start_time, start_time)
    steps = _first_given(:horizon, _horizon_len(outputs, horizon), :len, len)
    _check_given_window(outputs, initial_time, horizon, start, steps)
    return (start_time = start, len = steps)
end

# Check the window only when it was given as `initial_time` or `horizon`.
_check_given_window(::IS.Outputs, ::Nothing, ::Nothing, start, steps) = nothing

function _check_given_window(outputs::IS.Outputs, initial_time, horizon, start, steps)
    _check_time_window(realized_timestamps(outputs), start, steps)
    return
end

_start_index(::AbstractVector{DateTime}, ::Nothing) = 1

function _start_index(timestamps::AbstractVector{DateTime}, start::DateTime)
    if !(start in timestamps)
        throw(
            ArgumentError(
                "initial_time $start is not one of the outputs timestamps " *
                "($(first(timestamps)) to $(last(timestamps)))",
            ),
        )
    end
    return findfirst(==(start), timestamps)
end

function _check_time_window(timestamps::AbstractVector{DateTime}, start, steps)
    start_index = _start_index(timestamps, start)
    _check_horizon_steps(timestamps, start_index, steps)
    return
end

_check_horizon_steps(::AbstractVector{DateTime}, ::Int, ::Nothing) = nothing

function _check_horizon_steps(
    timestamps::AbstractVector{DateTime},
    start_index::Int,
    steps::Integer,
)
    if steps < 1
        throw(ArgumentError("horizon must be at least one time step, got $steps"))
    end
    if steps > length(timestamps) - start_index + 1
        throw(
            ArgumentError(
                "a horizon of $steps steps from $(timestamps[start_index]) runs past " *
                "the end of the outputs ($(last(timestamps)))",
            ),
        )
    end
    return
end

# Resolve the time window key words in `kwargs`. Other key words pass through. When no window
# key word is present, the result holds no window key words.
function _resolve_window_kwargs(outputs::IS.Outputs, kwargs)
    window_keys = (:initial_time, :horizon, :start_time, :len)
    other = Base.structdiff(values(kwargs), NamedTuple{window_keys})
    if !any(k -> haskey(kwargs, k), window_keys)
        return other
    end
    window = resolve_time_window(
        outputs;
        (k => kwargs[k] for k in window_keys if haskey(kwargs, k))...,
    )
    return merge(other, window)
end
