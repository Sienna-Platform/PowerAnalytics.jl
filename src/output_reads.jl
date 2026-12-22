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
