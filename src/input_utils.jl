# READING KEYS FROM OUTPUTS
"Name of the column that represents the time axis in computed DataFrames. Currently equal to `\"$DATETIME_COL\"`."
const DATETIME_COL = "DateTime"

"Name of a column that represents whole-of-`System` data. Currently equal to `\"$SYSTEM_COL\"`."
const SYSTEM_COL = "System"

"Supertype of the keys that name an outputs entry by its entry-type name."
abstract type AbstractNamedKey end

"""
An output variable named by its entry-type name rather than by the type itself.

PowerAnalytics reads outputs produced by packages it does not depend on — the power
variables live in PowerOperationsModels — so those entries are named, not typed. Give the
bare entry name, e.g. `VariableName("ActivePowerVariable")`; the component type is appended
at read time to form the encoded key the outputs store uses.

See also: [`AuxVariableName`](@ref)
"""
struct VariableName <: AbstractNamedKey
    name::String
end

"""
An output auxiliary variable named by its entry-type name rather than by the type itself.

See also: [`VariableName`](@ref)
"""
struct AuxVariableName <: AbstractNamedKey
    name::String
end

"""
An output parameter named by its entry-type name rather than by the type itself.

See also: [`VariableName`](@ref)
"""
struct ParameterName <: AbstractNamedKey
    name::String
end

"""
An output expression named by its entry-type name rather than by the type itself.

See also: [`VariableName`](@ref)
"""
struct ExpressionName <: AbstractNamedKey
    name::String
end

get_name(key::AbstractNamedKey) = key.name

"Compose the encoded key string the outputs store uses for a named entry."
_encode(key::AbstractNamedKey, ::Type{T}) where {T} =
    key.name * COMPONENT_NAME_DELIMITER * string(nameof(T))

_with_name(::VariableName, encoded::String) = VariableName(encoded)
_with_name(::AuxVariableName, encoded::String) = AuxVariableName(encoded)
_with_name(::ParameterName, encoded::String) = ParameterName(encoded)
_with_name(::ExpressionName, encoded::String) = ExpressionName(encoded)

"""
The single boundary between PowerAnalytics and an outputs artifact.

Returns a wide DataFrame: a `$DATETIME_COL` column plus one column per component.
"""
function read_key_wide end

"Build the key that fetches `entry` for a component of type `T`."
function _component_key(entry::AbstractNamedKey, ::Type{T}) where {T <: Component}
    return _with_name(entry, _encode(entry, T))
end

"Build the key that fetches a `System`-keyed `entry`."
function _system_key(entry::AbstractNamedKey)
    return _with_name(entry, _encode(entry, PSY.System))
end

"Human-readable form of a named key, for error messages."
_key_label(key::AbstractNamedKey) = get_name(key)

"Pull `comp`'s column out of a wide output frame, erroring with context when it is absent."
function _select_component_column(df::DataFrame, comp::Component, entry)
    name = get_name(comp)
    if !(name in names(df))
        throw(
            NoOutputError(
                "$name is not in the outputs for $(_key_label(entry)); " *
                "available columns are $(names(df))",
            ),
        )
    end
    return df[!, [DATETIME_COL, name]]
end

"""
Fetch one `Component`'s column of raw model outputs.

`entry` is a [`VariableName`](@ref), [`AuxVariableName`](@ref), [`ParameterName`](@ref), or
[`ExpressionName`](@ref).
"""
function read_component_output(
    outputs::IS.Outputs,
    entry,
    comp::Component;
    start_time::Union{Nothing, DateTime} = nothing,
    len::Union{Int, Nothing} = nothing,
)
    key = _component_key(entry, typeof(comp))
    df = read_key_wide(outputs, key; start_time = start_time, len = len)
    return _select_component_column(df, comp, entry)
end

"""
Fetch one component's column from a `PSY.System`-keyed entry.

The model's index set decides the columns — reference buses under the bus-balance network
models, `PSY.Area` under the area ones — so `comp` must be one of them. A `System`-keyed
entry carries one column per index member, not a single system-wide column.
"""
function read_system_indexed_output(
    outputs::IS.Outputs,
    entry,
    comp::Component;
    start_time::Union{Nothing, DateTime} = nothing,
    len::Union{Int, Nothing} = nothing,
)
    key = _system_key(entry)
    df = read_key_wide(outputs, key; start_time = start_time, len = len)
    return _select_component_column(df, comp, entry)
end

# WIDE READ OF A LoadedOutputs
struct ExecutionRole end
struct HorizonRole end
struct TimeRole end
struct ComponentRole end

_role(::IS.ExecutionAxis) = ExecutionRole()
_role(::IS.HorizonAxis) = HorizonRole()
_role(::IS.TimeAxis) = TimeRole()
_role(::IS.ComponentAxis) = ComponentRole()

"Dataset key without a trailing delimiter when `meta` is empty."
function _dataset_label(d::IS.OutputDataset)
    parts = [IS.get_entry_type(d), IS.get_component_type(d)]
    if !isempty(IS.get_meta(d))
        push!(parts, IS.get_meta(d))
    end
    return join(parts, COMPONENT_NAME_DELIMITER)
end

function _unsupported_layout(o::LoadedOutputs, d::IS.OutputDataset, names)
    throw(
        ArgumentError(
            "model $(get_model_name(o)): the wide read cannot show dataset " *
            "$(_dataset_label(d)) with axes $(join(reverse(names), ", "))",
        ),
    )
end

function _find_dataset(o::LoadedOutputs, key::AbstractNamedKey)
    parts = split(get_name(key), COMPONENT_NAME_DELIMITER)
    if length(parts) < 2
        throw(
            ArgumentError(
                "model $(get_model_name(o)): key $(get_name(key)) needs the form " *
                "<EntryType>$(COMPONENT_NAME_DELIMITER)<ComponentType>",
            ),
        )
    end
    meta = join(parts[3:end], COMPONENT_NAME_DELIMITER)
    for d in IS.get_datasets(get_model(o))
        if IS.get_entry_type(d) == parts[1] &&
           IS.get_component_type(d) == parts[2] &&
           IS.get_meta(d) == meta
            return d
        end
    end
    throw(
        NoOutputError(
            "model $(get_model_name(o)) has no dataset $(get_name(key))",
        ),
    )
end

function _stored_timestamps(o::LoadedOutputs, name::AbstractString)
    return IS.get_timestamps(IS.read_axis_data(get_reader(o), get_model_name(o), name))
end

function _labels(o::LoadedOutputs, d, name::AbstractString)
    labels = IS.get_labels(IS.read_axis_data(get_reader(o), get_model_name(o), name))
    if size(labels, 1) != 1
        throw(
            ArgumentError(
                "model $(get_model_name(o)): dataset $(_dataset_label(d)) has " *
                "$(size(labels, 1)) columns per component, the wide read shows one",
            ),
        )
    end
    return vec(labels)
end

# Rows kept from each execution: all steps for one execution, else one interval.
function _steps_per_execution(exec::IS.ExecutionAxis, horizon::IS.HorizonAxis, o, what)
    interval = IS.get_interval(exec)
    resolution = IS.get_resolution(horizon)
    if IS.axis_length(exec) == 1
        return IS.axis_length(horizon)
    end
    n = div(interval, resolution)
    if !iszero(rem(interval, resolution)) || n < 1 || n > IS.axis_length(horizon)
        throw(
            ArgumentError(
                "model $(get_model_name(o)): $what has an " *
                "interval of $interval and a resolution of $resolution. The interval " *
                "must hold 1 to $(IS.axis_length(horizon)) whole resolution steps",
            ),
        )
    end
    return n
end

# The first `n` steps of each execution, in order.
function _joined_timestamps(starts, horizon::IS.HorizonAxis, n)
    res = IS.get_resolution(horizon)
    return [starts[e] + (h - 1) * res for e in eachindex(starts) for h in 1:n]
end

# Each `_realize` returns (timestamps, matrix with one row per timestamp).
function _realize(
    ::Tuple{HorizonRole, ComponentRole, ExecutionRole},
    o, d, arr, names, axes,
)
    horizon, _, exec = axes
    n = _steps_per_execution(exec, horizon, o, "dataset $(_dataset_label(d))")
    starts = _stored_timestamps(o, names[3])
    ts = _joined_timestamps(starts, horizon, n)
    mat = vcat((arr[1:n, :, e] for e in 1:size(arr, 3))...)
    return ts, mat
end

function _realize(::Tuple{ComponentRole, ExecutionRole}, o, d, arr, names, axes)
    return _stored_timestamps(o, names[2]), permutedims(arr)
end

function _realize(::Tuple{ComponentRole, TimeRole}, o, d, arr, names, axes)
    return _stored_timestamps(o, names[2]), permutedims(arr)
end

function _realize(roles, o, d, arr, names, axes)
    return _unsupported_layout(o, d, names)
end

function _component_axis_name(::Tuple{HorizonRole, ComponentRole, ExecutionRole}, names)
    return names[2]
end
function _component_axis_name(::Tuple{ComponentRole, ExecutionRole}, names)
    return names[1]
end
function _component_axis_name(::Tuple{ComponentRole, TimeRole}, names)
    return names[1]
end

function _slice_rows(df::DataFrame, start_time, len)
    if !isnothing(start_time)
        df = filter(DATETIME_COL => >=(start_time), df)
    end
    if !isnothing(len)
        df = first(df, len)
    end
    return df
end

function _realize_dataset(o::LoadedOutputs, d::IS.OutputDataset)
    arr, names = IS.read_dataset(
        get_reader(o),
        get_model_name(o),
        IS.get_entry_type(d),
        IS.get_component_type(d);
        meta = IS.get_meta(d),
    )
    axes = Tuple(IS.get_axis(get_reader(o), get_model_name(o), n) for n in names)
    roles = map(_role, axes)
    ts, mat = _realize(roles, o, d, arr, names, axes)
    labels = _labels(o, d, _component_axis_name(roles, names))
    return ts, mat, labels
end

function _read_wide(o::LoadedOutputs, key::AbstractNamedKey, start_time, len)
    d = _find_dataset(o, key)
    ts, mat, labels = _realize_dataset(o, d)
    mat = to_natural_units(mat, d, get_base_power(o), get_model_name(o))
    df = DataFrame(mat, labels)
    DataFrames.insertcols!(df, 1, DATETIME_COL => ts)
    return _slice_rows(df, start_time, len)
end

"""
Read a named key from `o` as a wide `DataFrame`: `$DATETIME_COL` plus one column per
component label, in natural units. Decision-model executions join into one time axis.
"""
function read_key_wide(
    o::LoadedOutputs,
    key::AbstractNamedKey;
    start_time::Union{Nothing, DateTime} = nothing,
    len::Union{Int, Nothing} = nothing,
)
    return _read_wide(o, key, start_time, len)
end
