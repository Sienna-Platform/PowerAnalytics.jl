# REALIZED OUTPUTS
function _has_model_axis(o::LoadedOutputs, ::Type{T}) where {T <: IS.OutputAxis}
    return any(a -> IS.axis_name(a) == IS.axis_name(T), IS.get_axes(get_model(o)))
end

function _model_axis(o::LoadedOutputs, ::Type{T}) where {T <: IS.OutputAxis}
    return IS.get_axis(get_reader(o), get_model_name(o), IS.axis_name(T))
end

function _model_timestamps(o::LoadedOutputs)
    if _has_model_axis(o, IS.TimeAxis)
        return _stored_timestamps(o, IS.axis_name(IS.TimeAxis))
    end
    if !_has_model_axis(o, IS.ExecutionAxis)
        throw(
            ArgumentError(
                "model $(get_model_name(o)) has neither a time nor an execution axis",
            ),
        )
    end
    starts = _stored_timestamps(o, IS.axis_name(IS.ExecutionAxis))
    if !_has_model_axis(o, IS.HorizonAxis)
        return starts
    end
    horizon = _model_axis(o, IS.HorizonAxis)
    n = _steps_per_execution(_model_axis(o, IS.ExecutionAxis), horizon, o, "the model")
    return _joined_timestamps(starts, horizon, n)
end

"""
Return the timestamps of the wide frames of `o`, taken from the axes of its model. A decision
model joins its execution and horizon axes, and an emulation model gives its time axis.
Throw `ArgumentError` when the model has neither a time nor an execution axis.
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
