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
entry-type name, e.g. `VariableName("ActivePowerVariable")`. A read for a component selects
the dataset of that entry type whose component columns are the component's type and whose
qualifiers equal `qualifiers`, e.g. `Dict("bound" => "upper")`. [`read_key_wide`](@ref)
takes the dataset name instead, e.g. `VariableName("ActivePowerVariable__ThermalStandard")`.
`qualifiers` is a keyword argument that defaults to none. A read throws `ArgumentError` when
the dataset's `container` annotation is not `"variables"`.

See also: [`AuxVariableName`](@ref)
"""
struct VariableName <: AbstractNamedKey
    name::String
    qualifiers::Dict{String, String}
end

function VariableName(
    name::AbstractString;
    qualifiers::AbstractDict = Dict{String, String}(),
)
    return VariableName(String(name), Dict{String, String}(qualifiers))
end

"""
Name the dataset of the entry type `entry` for the components of type `component`, with no
qualifiers. `VariableName(ActivePowerVariable, ThermalStandard)` names
`"ActivePowerVariable__ThermalStandard"`.
"""
function VariableName(entry::Type, component::Type)
    return VariableName(_key_name(entry, component))
end

"""
An output auxiliary variable named by its entry-type name rather than by the type itself.
Pass `qualifiers`, e.g. `Dict("power" => "reactive")`, to select the dataset whose
qualifiers equal them. A read throws `ArgumentError` when the dataset's `container`
annotation is not `"aux_variables"`.

See also: [`VariableName`](@ref)
"""
struct AuxVariableName <: AbstractNamedKey
    name::String
    qualifiers::Dict{String, String}
end

function AuxVariableName(
    name::AbstractString;
    qualifiers::AbstractDict = Dict{String, String}(),
)
    return AuxVariableName(String(name), Dict{String, String}(qualifiers))
end

"""
Name the dataset of the entry type `entry` for the components of type `component`, with no
qualifiers. `AuxVariableName(TimeDurationOn, ThermalStandard)` names
`"TimeDurationOn__ThermalStandard"`.
"""
function AuxVariableName(entry::Type, component::Type)
    return AuxVariableName(_key_name(entry, component))
end

"""
An output parameter named by its entry-type name rather than by the type itself.
Pass `qualifiers`, e.g. `Dict("power" => "reactive")`, to select the dataset whose
qualifiers equal them. A read throws `ArgumentError` when the dataset's `container`
annotation is not `"parameters"`.

See also: [`VariableName`](@ref)
"""
struct ParameterName <: AbstractNamedKey
    name::String
    qualifiers::Dict{String, String}
end

function ParameterName(
    name::AbstractString;
    qualifiers::AbstractDict = Dict{String, String}(),
)
    return ParameterName(String(name), Dict{String, String}(qualifiers))
end

"""
Name the dataset of the entry type `entry` for the components of type `component`, with no
qualifiers. `ParameterName(ActivePowerTimeSeriesParameter, PowerLoad)` names
`"ActivePowerTimeSeriesParameter__PowerLoad"`.
"""
function ParameterName(entry::Type, component::Type)
    return ParameterName(_key_name(entry, component))
end

"""
An output expression named by its entry-type name rather than by the type itself.
Pass `qualifiers`, e.g. `Dict("power" => "reactive")`, to select the dataset whose
qualifiers equal them. A read throws `ArgumentError` when the dataset's `container`
annotation is not `"expressions"`.

See also: [`VariableName`](@ref)
"""
struct ExpressionName <: AbstractNamedKey
    name::String
    qualifiers::Dict{String, String}
end

function ExpressionName(
    name::AbstractString;
    qualifiers::AbstractDict = Dict{String, String}(),
)
    return ExpressionName(String(name), Dict{String, String}(qualifiers))
end

"""
Name the dataset of the entry type `entry` for the components of type `component`, with no
qualifiers. `ExpressionName(ProductionCostExpression, ThermalStandard)` names
`"ProductionCostExpression__ThermalStandard"`.
"""
function ExpressionName(entry::Type, component::Type)
    return ExpressionName(_key_name(entry, component))
end

"""
The dual of an output constraint, named by its entry-type name rather than by the type itself.

A model stores the dual of a power constraint in the system base, as USD per per-unit power
per hour, at any resolution. The reader divides it by the base power of the model, which
gives USD/MWh. A dual keeps the sign the solver gave it. A dual of a bounded constraint has
one dataset per bound, so pass `qualifiers`, e.g.
`DualName("RangeConstraint"; qualifiers = Dict("bound" => "upper"))`, to select one. A read
throws `ArgumentError` when the dataset's `container` annotation is not `"duals"`.

See also: [`VariableName`](@ref)
"""
struct DualName <: AbstractNamedKey
    name::String
    qualifiers::Dict{String, String}
end

function DualName(name::AbstractString; qualifiers::AbstractDict = Dict{String, String}())
    return DualName(String(name), Dict{String, String}(qualifiers))
end

"""
Name the dataset of the entry type `entry` for the components of type `component`, with no
qualifiers. `DualName(CopperPlateBalanceConstraint, System)` names
`"CopperPlateBalanceConstraint__System"`.
"""
function DualName(entry::Type, component::Type)
    return DualName(_key_name(entry, component))
end

# A dataset name drops the trailing type parameters of a component type that are free or name
# a unit system, so that a component's concrete type and its bare type give one name.
_drops_param(::TypeVar) = true
_drops_param(::Type{<:IS.AbstractUnitSystem}) = true
_drops_param(::Any) = false

function _rewrap(wrapper::Type, params::Vector{Any})
    if isempty(params)
        return wrapper
    end
    return wrapper{params...}
end

function _key_type_name(::Type{U}) where {U}
    base = Base.unwrap_unionall(U)
    params = collect(Any, base.parameters)
    while !isempty(params) && _drops_param(last(params))
        pop!(params)
    end
    canonical = _rewrap(base.name.wrapper, params)
    return replace(replace(IS.strip_module_name(canonical), "{" => "__"), "}" => "")
end

function _key_name(entry::Type, component::Type)
    return IS.strip_module_name(entry) * "__" * _key_type_name(component)
end

get_name(key::AbstractNamedKey) = key.name
get_qualifiers(key::AbstractNamedKey) = key.qualifiers

# The `qualifiers` field is a `Dict`, which the default `==` of a struct compares by identity.
function Base.:(==)(a::T, b::T) where {T <: AbstractNamedKey}
    return get_name(a) == get_name(b) && get_qualifiers(a) == get_qualifiers(b)
end

function Base.hash(key::AbstractNamedKey, h::UInt)
    return hash(get_qualifiers(key), hash(get_name(key), hash(typeof(key), h)))
end

# The `container` annotation of the datasets each key kind reads.
_container_name(::Type{VariableName}) = "variables"
_container_name(::Type{AuxVariableName}) = "aux_variables"
_container_name(::Type{ParameterName}) = "parameters"
_container_name(::Type{ExpressionName}) = "expressions"
_container_name(::Type{DualName}) = "duals"

"Pull `comp`'s column out of a wide output frame, erroring with context when it is absent."
function _select_component_column(df::DataFrame, comp::Component, entry)
    name = get_name(comp)
    if !hasproperty(df, name)
        throw(
            NoOutputError(
                "$name is not in the outputs for $(get_name(entry)); " *
                "available columns are $(names(df))",
            ),
        )
    end
    return df[:, [DATETIME_COL, name]]
end

"""
Fetch one `Component`'s column of raw model outputs.

`entry` is a [`VariableName`](@ref), [`AuxVariableName`](@ref), [`ParameterName`](@ref),
[`ExpressionName`](@ref), or [`DualName`](@ref).
"""
function read_component_output(
    outputs::IS.Outputs,
    entry,
    comp::Component;
    start_time::Union{Nothing, DateTime} = nothing,
    len::Union{Int, Nothing} = nothing,
)
    df = _entry_frame(outputs, entry, comp, start_time, len)
    return _select_component_column(df, comp, entry)
end

"""
Fetch one column of a system-wide entry, such as the system balance slacks, whose rows are
the model's balance regions.

Under `CopperPlateNetworkModel` and `PTDFNetworkModel` the entry has one row per
subnetwork, on the `subnetworks` aggregate axis, and the members of a row are the buses of
its subnetwork. `comp` is then the `PSY.ACBus` that is the reference bus of a subnetwork,
and the column, named by the bus, holds its subnetwork's row. Under the area-balance network
models the entry is on a `PSY.Area` component axis, and `comp` is a `PSY.Area`.

Throw `NoOutputError` when no subnetwork row holds the bus `comp`, when the bus is not the
reference bus of the row that holds it, or when `comp` is neither a bus nor an area.
"""
function read_system_indexed_output(
    outputs::IS.Outputs,
    entry,
    comp::Component;
    start_time::Union{Nothing, DateTime} = nothing,
    len::Union{Int, Nothing} = nothing,
)
    return _system_indexed_column(outputs, entry, comp, start_time, len)
end

function _system_indexed_column(
    o::LoadedOutputs,
    entry::AbstractNamedKey,
    area::PSY.Area,
    start_time,
    len,
)
    df = _entry_frame(o, entry, area, start_time, len)
    return _select_component_column(df, area, entry)
end

function _system_indexed_column(
    o::LoadedOutputs,
    entry::AbstractNamedKey,
    bus::PSY.ACBus,
    start_time,
    len,
)
    rows = _read_aggregate_rows(o, entry, SUBNETWORKS_AXIS, start_time, len)
    label = _subnetwork_row(o, entry, bus, rows)
    df = rows.frame[:, [DATETIME_COL, label]]
    DataFrames.rename!(df, label => get_name(bus))
    return df
end

function _system_indexed_column(
    o::LoadedOutputs,
    entry::AbstractNamedKey,
    comp::Component,
    ::Any,
    ::Any,
)
    model = get_model(o)
    entry_type = get_name(entry)
    candidates = _entry_datasets(model, entry_type)
    throw(
        NoOutputError(
            "model $(get_model_name(o)): $(nameof(typeof(comp))) $(get_name(comp)) " *
            "selects no row of entry type $entry_type. A system-indexed read selects a " *
            "subnetwork row by the ACBus that is its reference bus, or an Area row by the " *
            "Area. " * _candidates_text(model, entry_type, candidates),
        ),
    )
end

# The label of the subnetwork row of `rows` whose reference bus is `bus`. A subnetwork row is
# labeled with the number of its reference bus.
function _subnetwork_row(
    o::LoadedOutputs,
    entry::AbstractNamedKey,
    bus::PSY.ACBus,
    rows::NamedTuple,
)
    id = IS.get_id(bus)
    holding = sort!([label for (label, ids) in rows.members if id in ids])
    bus_text = "ACBus $(get_name(bus)) (number $(PSY.get_number(bus)), id $id)"
    if isempty(holding)
        throw(
            NoOutputError(
                "model $(get_model_name(o)): no subnetwork row of entry type " *
                "$(get_name(entry)) holds $bus_text. The rows are " *
                join(sort!(collect(keys(rows.members))), ", "),
            ),
        )
    end
    if length(holding) > 1
        throw(
            ArgumentError(
                "model $(get_model_name(o)): $bus_text is a member of the subnetwork rows " *
                join(("$l (dataset $(rows.datasets[l]))" for l in holding), ", ") *
                " of entry type $(get_name(entry))",
            ),
        )
    end
    label = only(holding)
    if label != string(PSY.get_number(bus))
        throw(
            NoOutputError(
                "model $(get_model_name(o)): $bus_text is in the subnetwork row $label " *
                "of dataset $(rows.datasets[label]), whose reference bus is bus number " *
                "$label. Select the reference bus of each subnetwork.",
            ),
        )
    end
    return label
end

# WIDE READ OF A LoadedOutputs
function _entry_frame(
    o::LoadedOutputs,
    entry::AbstractNamedKey,
    ::Type{T},
    start_time,
    len,
) where {T}
    d = _select_dataset(o, entry, [string(nameof(T))])
    return _wide_frame(o, d, start_time, len)
end

function _entry_frame(
    o::LoadedOutputs,
    entry::AbstractNamedKey,
    comp::Component,
    start_time,
    len,
)
    d = _select_dataset(o, entry, [string(nameof(typeof(comp)))], comp)
    return _wide_frame(o, d, start_time, len)
end

function _find_dataset(o::LoadedOutputs, name::AbstractString)
    datasets = IS.get_datasets(get_model(o))
    i = findfirst(d -> IS.get_name(d) == name, datasets)
    if isnothing(i)
        throw(NoOutputError("model $(get_model_name(o)) has no dataset $name"))
    end
    return datasets[i]
end

function _find_dataset(o::LoadedOutputs, key::AbstractNamedKey)
    d = _find_dataset(o, get_name(key))
    _check_container(o, d, key)
    _check_qualifiers(o, d, key)
    return d
end

# The name selects the dataset, so a key without qualifiers needs no check.
function _check_qualifiers(o::LoadedOutputs, d::IS.OutputDataset, key::AbstractNamedKey)
    qualifiers = get_qualifiers(key)
    if isempty(qualifiers) || qualifiers == IS.get_qualifiers(d)
        return
    end
    throw(
        ArgumentError(
            "model $(get_model_name(o)): dataset $(IS.get_name(d)) has qualifiers " *
            "$(_qualifier_text(IS.get_qualifiers(d))), and the key gives " *
            _qualifier_text(qualifiers),
        ),
    )
end

# A dataset without a `container` annotation, such as a power-flow output, reads with any
# key kind.
function _check_container(o::LoadedOutputs, d::IS.OutputDataset, key::AbstractNamedKey)
    annotations = IS.get_annotations(d)
    if !haskey(annotations, "container")
        return
    end
    container = annotations["container"]
    expected = _container_name(typeof(key))
    if container != expected
        throw(
            ArgumentError(
                "model $(get_model_name(o)): dataset $(IS.get_name(d)) is in container " *
                "$container, and a $(nameof(typeof(key))) reads container $expected",
            ),
        )
    end
    return
end

_qualifier_text(qualifiers::AbstractDict) =
    "{" * join(("$k = $v" for (k, v) in sort!(collect(qualifiers))), ", ") * "}"

_column_types_text(types::Vector{Vector{String}}) =
    join(("[" * join(t, ", ") * "]" for t in types), ", ")

function _dataset_text(model::IS.OutputsModel, d::IS.OutputDataset)
    return "$(IS.get_name(d)) (qualifiers $(_qualifier_text(IS.get_qualifiers(d))), " *
           "component columns $(_column_types_text(IS.component_column_types(model, d))))"
end

function _datasets_text(model::IS.OutputsModel, datasets::Vector{IS.OutputDataset})
    return join((_dataset_text(model, d) for d in datasets), "; ")
end

function _entry_datasets(model::IS.OutputsModel, entry_type::String)
    return filter(d -> IS.get_entry_type(d) == entry_type, IS.get_datasets(model))
end

# The datasets of `model` with the entry type of `key`, and those of them whose qualifiers
# equal those of `key` and whose one component axis has the columns `column_types`.
function _matching_datasets(
    model::IS.OutputsModel,
    key::AbstractNamedKey,
    column_types::Vector{String},
)
    candidates = _entry_datasets(model, get_name(key))
    matches = filter(
        d ->
            IS.get_qualifiers(d) == get_qualifiers(key) &&
                IS.component_column_types(model, d) == [column_types],
        candidates,
    )
    return candidates, matches
end

function _wanted_text(key::AbstractNamedKey, column_types::Vector{String})
    return "qualifiers $(_qualifier_text(get_qualifiers(key))) and component columns " *
           _column_types_text([column_types])
end

function _candidates_text(
    model::IS.OutputsModel,
    entry_type::String,
    candidates::Vector{IS.OutputDataset},
)
    if isempty(candidates)
        return "The model has no dataset of entry type $entry_type."
    end
    return "The datasets of entry type $entry_type: $(_datasets_text(model, candidates))."
end

# The one dataset of `matches`, after the container check.
function _only_dataset(
    o::LoadedOutputs,
    model::IS.OutputsModel,
    key::AbstractNamedKey,
    column_types::Vector{String},
    candidates::Vector{IS.OutputDataset},
    matches::Vector{IS.OutputDataset},
)
    entry_type = get_name(key)
    if isempty(matches)
        throw(
            NoOutputError(
                "model $(get_model_name(o)): no dataset of entry type $entry_type has " *
                "$(_wanted_text(key, column_types)). " *
                _candidates_text(model, entry_type, candidates),
            ),
        )
    end
    if length(matches) > 1
        throw(
            ArgumentError(
                "model $(get_model_name(o)): $(length(matches)) datasets of entry type " *
                "$entry_type have $(_wanted_text(key, column_types)): " *
                "$(_datasets_text(model, matches)). " *
                "Read one by its name with `read_key_wide`.",
            ),
        )
    end
    d = only(matches)
    _check_container(o, d, key)
    return d
end

"""
Return the dataset of `o` whose entry type is the name of `key`, whose qualifiers equal those
of `key`, and whose one component axis has the columns `column_types`. Throw `NoOutputError`
when no dataset matches and `ArgumentError` when several do; both list the candidates. Throw
`ArgumentError` when the dataset's `container` annotation does not match the kind of `key`.
"""
function _select_dataset(
    o::LoadedOutputs,
    key::AbstractNamedKey,
    column_types::Vector{String},
)
    model = get_model(o)
    candidates, matches = _matching_datasets(model, key, column_types)
    return _only_dataset(o, model, key, column_types, candidates, matches)
end

"""
Return the dataset of `o` that holds `comp`, selected as by
`_select_dataset(o, key, column_types)`. When several datasets match, keep those whose
component axis holds the id of `comp`: datasets of one entry type can split the components
of one type over subset axes. Datasets that share an axis signature hold disjoint rows;
matching ignores label, aggregate, and time axes, so two matches can both hold `comp`, and
then the read throws `ArgumentError` listing the datasets. Throw `NoOutputError` when none of
them holds `comp`.
"""
function _select_dataset(
    o::LoadedOutputs,
    key::AbstractNamedKey,
    column_types::Vector{String},
    comp::Component,
)
    model = get_model(o)
    candidates, matches = _matching_datasets(model, key, column_types)
    if length(matches) > 1
        id = IS.get_id(comp)
        matches = filter(d -> id in _axis_ids(o, _component_axis_name(model, d)), matches)
        if isempty(matches)
            entry_type = get_name(key)
            throw(
                NoOutputError(
                    "model $(get_model_name(o)): no dataset of entry type $entry_type " *
                    "with $(_wanted_text(key, column_types)) holds " *
                    "$(nameof(typeof(comp))) $(get_name(comp)) (id $id). " *
                    _candidates_text(model, entry_type, candidates),
                ),
            )
        end
    end
    return _only_dataset(o, model, key, column_types, candidates, matches)
end

# The name of the one component axis of `d`.
function _component_axis_name(model::IS.OutputsModel, d::IS.OutputDataset)
    names = String[]
    for axis in IS.get_dataset_axes(model, d)
        _push_component_axis_name!(names, axis)
    end
    return only(names)
end

_push_component_axis_name!(::Vector{String}, ::IS.OutputAxis) = nothing

function _push_component_axis_name!(names::Vector{String}, axis::IS.ComponentAxis)
    push!(names, IS.axis_name(axis))
    return
end

# The ids of the entities of the component axis `name`, read once per `o`.
function _axis_ids(o::LoadedOutputs, name::String)
    return get!(_get_axis_ids(o), name) do
        data = IS.read_axis_data(get_reader(o), get_model_name(o), name)
        return Set{Int64}(IS.get_ids(data))
    end
end

# AGGREGATE ROWS
"Aggregate axis of the rows of a `System`-keyed entry: one row per subnetwork."
const SUBNETWORKS_AXIS = "subnetworks"
"Aggregate axis of the parallel groups and series-chain constraint rows of branch entries."
const BRANCH_AGGREGATES_AXIS = "branch_aggregates"

# The non-time axes of `d`, in the order of the dataset axes.
function _row_axes(model::IS.OutputsModel, d::IS.OutputDataset)
    return IS.OutputAxis[
        axis for axis in IS.get_dataset_axes(model, d) if !_is_time_axis(axis)
    ]
end

# The parts of the axis signature of `d` for its non-time axes, in the order of its axes.
function _row_signature(model::IS.OutputsModel, d::IS.OutputDataset)
    return String[
        part for (axis, part) in
        zip(IS.get_dataset_axes(model, d), IS.axis_signature(model, d)) if
        !_is_time_axis(axis)
    ]
end

# `true` when the rows of `d` are on the aggregate axis `aggregate` alone: its one non-time
# axis is an aggregate axis whose name without its subset is `aggregate`.
function _has_aggregate_rows(model::IS.OutputsModel, d::IS.OutputDataset, aggregate::String)
    return _row_signature(model, d) == [string("aggregate:", aggregate)]
end

# The datasets of `model` with the entry type of `key`, and those of them whose qualifiers
# equal those of `key` and whose rows are on the aggregate axis `aggregate`.
function _matching_aggregate_datasets(
    model::IS.OutputsModel,
    key::AbstractNamedKey,
    aggregate::String,
)
    candidates = _entry_datasets(model, get_name(key))
    matches = filter(
        d ->
            IS.get_qualifiers(d) == get_qualifiers(key) &&
                _has_aggregate_rows(model, d, aggregate),
        candidates,
    )
    return candidates, matches
end

# The name, with its subset, of the aggregate axis of `d`. `_has_aggregate_rows` accepted
# `d`, so that axis is its one non-time axis.
_aggregate_axis_name(model::IS.OutputsModel, d::IS.OutputDataset) =
    IS.axis_name(only(_row_axes(model, d)))

"""
Return the rows that the datasets of `o` with the entry type and qualifiers of `key` hold on
the aggregate axis `aggregate`, as a named tuple:

  - `frame`: `$DATETIME_COL` and one column per row, named by its row label, in natural units;
  - `members`: the ids of the members of each row, by row label;
  - `datasets`: the name of the dataset that holds each row, by row label.

The datasets of one entry type can split the rows of one aggregate axis over subset axes,
such as the parallel groups that each concrete branch type writes; the read joins them.
A row label names its row and is never parsed. Throw `NoOutputError` when no dataset
matches. Throw `ArgumentError` when two datasets hold a row with the same label, or when a
dataset's `container` annotation does not match the kind of `key`.
"""
function _read_aggregate_rows(
    o::LoadedOutputs,
    key::AbstractNamedKey,
    aggregate::String,
    start_time,
    len,
)
    model = get_model(o)
    entry_type = get_name(key)
    candidates, matches = _matching_aggregate_datasets(model, key, aggregate)
    if isempty(matches)
        throw(
            NoOutputError(
                "model $(get_model_name(o)): no dataset of entry type $entry_type has " *
                "qualifiers $(_qualifier_text(get_qualifiers(key))) and rows on the " *
                "aggregate axis $aggregate. " *
                _candidates_text(model, entry_type, candidates),
            ),
        )
    end
    members = Dict{String, Vector{Int64}}()
    datasets = Dict{String, String}()
    frames = DataFrame[]
    for d in matches
        _check_container(o, d, key)
        data = IS.read_axis_data(
            get_reader(o), get_model_name(o), _aggregate_axis_name(model, d),
        )
        for (row, label) in enumerate(IS.get_labels(data))
            if haskey(members, label)
                throw(
                    ArgumentError(
                        "model $(get_model_name(o)): datasets $(datasets[label]) and " *
                        "$(IS.get_name(d)) of entry type $entry_type both hold an " *
                        "aggregate row labeled $label",
                    ),
                )
            end
            members[label] = collect(IS.get_member_ids(data, row))
            datasets[label] = IS.get_name(d)
        end
        push!(frames, _wide_frame(o, d, start_time, len))
    end
    return (frame = hcat_timed_dfs(frames...), members = members, datasets = datasets)
end

# The name of each row of a non-time axis. A component row joins the labels of its columns
# with `__`; a label row is its label; an aggregate row is its row label.
function _labels(o::LoadedOutputs, axis::IS.ComponentAxis)
    data = IS.read_axis_data(get_reader(o), get_model_name(o), IS.axis_name(axis))
    labels = IS.get_labels(data)
    return String[join(view(labels, :, i), "__") for i in axes(labels, 2)]
end

function _labels(o::LoadedOutputs, axis::IS.AggregateAxis)
    data = IS.read_axis_data(get_reader(o), get_model_name(o), IS.axis_name(axis))
    return IS.get_labels(data)
end

_labels(::LoadedOutputs, axis::IS.LabelAxis) = IS.get_labels(axis)

# The names of the columns of the product of the rows of the non-time axes. `rows` is in the
# order of the array that IS returns, so the first axis varies fastest. A name joins its row
# names in the order of the dataset axes, which is the reverse.
_column_names(rows) = rows

function _column_names(first_rows, second_rows)
    return vec([string(b, "__", a) for a in first_rows, b in second_rows])
end

# The row names of each non-time axis of `d`, in the order of the array that IS returns.
function _column_rows(o::LoadedOutputs, d::IS.OutputDataset)::Tuple
    return Tuple(_labels(o, axis) for axis in reverse(_row_axes(get_model(o), d)))
end

# Rows kept from each execution: one interval when the model's executions join into one
# series, else all steps of its single execution.
function _steps_per_execution(exec::IS.ExecutionAxis, horizon::IS.HorizonAxis, o, what)
    resolution = IS.get_resolution(horizon)
    if resolution <= zero(resolution)
        throw(
            ArgumentError(
                "model $(get_model_name(o)): $what has a horizon resolution of " *
                "$resolution. The resolution must be positive",
            ),
        )
    end
    if IS.get_supports_realized_values_post_calculation(get_model(o))
        return div(IS.get_interval(exec), resolution)
    end
    if IS.axis_length(exec) == 1
        return IS.axis_length(horizon)
    end
    throw(
        ArgumentError(
            "model $(get_model_name(o)): $what has $(IS.axis_length(exec)) executions " *
            "and supports_realized_values_post_calculation = false, so its executions " *
            "do not join into one series. Read them with read_executions.",
        ),
    )
end

# The first `n` steps of each execution, in order.
function _joined_timestamps(starts, horizon::IS.HorizonAxis, n)
    res = IS.get_resolution(horizon)
    return [starts[e] + (h - 1) * res for e in eachindex(starts) for h in 1:n]
end

# Rows of the sorted `ts` at or after `start_time`, at most `len` of them.
function _window(ts::AbstractVector{DateTime}, start_time, len)
    first_row = _first_row(ts, start_time)
    return first_row:_last_row(ts, first_row, len)
end

_first_row(::AbstractVector{DateTime}, ::Nothing) = 1
_first_row(ts::AbstractVector{DateTime}, start_time::DateTime) =
    searchsortedfirst(ts, start_time)
_last_row(ts::AbstractVector{DateTime}, ::Int, ::Nothing) = length(ts)
_last_row(ts::AbstractVector{DateTime}, first_row::Int, len::Int) =
    first_row + min(len, length(ts) - first_row + 1) - 1

# Executions that hold `rows` when each execution gives `n` rows. An empty window reads one
# execution, so the read still gives the element type and the labels.
function _execution_range(rows::UnitRange{Int}, n::Int)
    if isempty(rows)
        return 1:1
    end
    return (div(first(rows) - 1, n) + 1):(div(last(rows) - 1, n) + 1)
end

_selected_executions(::Colon, n::Int) = 1:n
_selected_executions(executions::UnitRange{Int}, ::Int) = executions

# The array of `d` at `executions`, positions of its execution or time axis, which is the last
# dimension. A `SKIPPED` position is `missing`, and so is an `UNWRITTEN` one when `o` ignores
# the status of the artifact. The element type admits `missing` only when a position needs it.
function _read_executions(
    o::LoadedOutputs,
    d::IS.OutputDataset,
    executions::Union{Colon, UnitRange{Int}},
)::AbstractArray
    reader, model, dataset = get_reader(o), get_model_name(o), IS.get_name(d)
    statuses = IS.read_part_status(reader, model, dataset)
    positions = _selected_executions(executions, length(statuses))
    unwritten = filter(p -> statuses[p] == IS.PartStatus.UNWRITTEN, positions)
    if !isempty(unwritten) && !_get_ignore_status(o)
        throw(
            ArgumentError(
                "model $model: dataset $dataset has positions $unwritten with status " *
                "UNWRITTEN. Load with ignore_status = true to read them as missing.",
            ),
        )
    end
    arr, _ = IS.read_dataset(
        reader, model, dataset; execution = executions, require_written = false,
    )
    absent = findall(!=(IS.PartStatus.WRITTEN), view(statuses, positions))
    return _with_missing(arr, absent)
end

# `arr`, or a copy that is `missing` at the indices `absent` of its last dimension when there
# are any.
function _with_missing(arr::AbstractArray{T, N}, absent::Vector{Int}) where {T, N}
    if isempty(absent)
        return arr
    end
    result = Array{Union{Missing, T}, N}(arr)
    selectdim(result, N, absent) .= missing
    return result
end

# The rows of the wide frame `frame` that hold a `missing` value.
_absent_rows(frame::DataFrame) = .!DataFrames.completecases(frame)

# One vector per component of the stacked rows `rows`; row `i` is step `(i - 1) % n + 1` of
# execution `(i - 1) ÷ n + 1`, counted from the first execution read.
function _stack_columns(arr::AbstractArray{T, 3}, n::Int, rows) where {T}
    columns = [Vector{T}(undef, length(rows)) for _ in axes(arr, 2)]
    for (c, column) in enumerate(columns), (k, i) in enumerate(rows)
        e, h = divrem(i - 1, n)
        column[k] = arr[h + 1, c, e + 1]
    end
    return columns
end

_row_columns(arr::AbstractMatrix, rows) = [arr[c, rows] for c in axes(arr, 1)]

_is_time_axis(::IS.OutputAxis) = false
_is_time_axis(::IS.TimeAxis) = true
_is_time_axis(::IS.ExecutionAxis) = true
_is_time_axis(::IS.HorizonAxis) = true

# `arr` with its dimensions in the order `perm`; `arr` itself, uncopied, when `perm` keeps the order.
function _permute(arr::AbstractArray, perm::Vector{Int})
    if issorted(perm)
        return arr
    end
    return permutedims(arr, perm)
end

# `arr` with its dimensions in the order `perm`, as an array over the first dimension, the
# product of the middle dimensions (the first of them varies fastest), and the last.
function _merge_middle(arr::AbstractArray, perm::Vector{Int})
    permuted = _permute(arr, perm)
    return reshape(permuted, size(permuted, 1), :, size(permuted, ndims(permuted)))
end

# `arr` with its dimensions in the order `perm`, as an array over the product of the leading
# dimensions (the first of them varies fastest) and the last.
function _merge_leading(arr::AbstractArray, perm::Vector{Int})
    permuted = _permute(arr, perm)
    return reshape(permuted, :, size(permuted, ndims(permuted)))
end

# The positions in `axes` of the time axes and of the one or two other axes of `d`.
function _axis_positions(o::LoadedOutputs, d::IS.OutputDataset, axes)
    time_pos = findall(_is_time_axis, axes)
    other_pos = findall(!_is_time_axis, axes)
    if !(length(other_pos) in 1:2)
        throw(
            ArgumentError(
                "model $(get_model_name(o)): the wide read shows one or two axes besides " *
                "time, and dataset $(IS.get_name(d)) has $(length(other_pos)), with axes " *
                join(reverse(map(IS.axis_name, axes)), ", "),
            ),
        )
    end
    return time_pos, other_pos
end

# Returns (timestamps, one vector per column, column names). `axes` are in the order of the
# array that IS returns. A `_read_time_layout` method per set of time axes reorders the
# dimensions to the time dimensions around the non-time ones.
function _read_layout(o, d, axes, start_time, len)
    time_pos, other_pos = _axis_positions(o, d, axes)
    column_names = _column_names(_column_rows(o, d)...)
    ts, columns = _read_time_layout(
        Tuple(axes[time_pos]), time_pos, other_pos, o, d, start_time, len,
    )
    return ts, columns, column_names
end

function _read_time_layout(
    time_axes::Tuple{IS.HorizonAxis, IS.ExecutionAxis},
    time_pos, other_pos, o, d, start_time, len,
)
    horizon, exec = time_axes
    n = _steps_per_execution(exec, horizon, o, "dataset $(IS.get_name(d))")
    ts = _joined_timestamps(IS.axis_timestamps(exec), horizon, n)
    rows = _window(ts, start_time, len)
    executions = _execution_range(rows, n)
    arr = _merge_middle(
        _read_executions(o, d, executions), [time_pos[1]; other_pos; time_pos[2]],
    )
    columns = _stack_columns(arr, n, rows .- (first(executions) - 1) * n)
    return ts[rows], columns
end

function _read_time_layout(
    time_axes::Tuple{IS.ExecutionAxis},
    time_pos, other_pos, o, d, start_time, len,
)
    ts = IS.axis_timestamps(only(time_axes))
    rows = _window(ts, start_time, len)
    executions = _execution_range(rows, 1)
    arr = _merge_leading(_read_executions(o, d, executions), [other_pos; time_pos])
    return ts[rows], _row_columns(arr, rows .- (first(executions) - 1))
end

function _read_time_layout(
    time_axes::Tuple{IS.TimeAxis},
    time_pos, other_pos, o, d, start_time, len,
)
    ts = IS.axis_timestamps(only(time_axes))
    rows = _window(ts, start_time, len)
    arr = _merge_leading(_read_executions(o, d, Colon()), [other_pos; time_pos])
    return ts[rows], _row_columns(arr, rows)
end

function _read_time_layout(time_axes, time_pos, other_pos, o, d, start_time, len)
    return _throw_time_axes(o, d, time_axes)
end

function _throw_time_axes(o::LoadedOutputs, d::IS.OutputDataset, time_axes)
    throw(
        ArgumentError(
            "model $(get_model_name(o)): the wide read cannot show dataset " *
            "$(IS.get_name(d)) with time axes " *
            join(reverse(map(IS.axis_name, time_axes)), ", "),
        ),
    )
end

# Only an SU dataset needs `base_power`; the others do not require the model to hold it.
_base_power(::IS.AbstractUnitSystem, ::LoadedOutputs) = 1.0
_base_power(::IS.SystemBaseUnit, o::LoadedOutputs) = get_base_power(o)

# Function barrier: `columns` is concrete here even when `_read_layout` is not inferred.
function _build_frame(o::LoadedOutputs, d::IS.OutputDataset, ts, columns::Vector, labels)
    if length(columns) != length(labels)
        throw(
            ArgumentError(
                "model $(get_model_name(o)): dataset $(IS.get_name(d)) has " *
                "$(length(columns)) columns and $(length(labels)) column names",
            ),
        )
    end
    natural = _to_natural(
        columns, d, _base_power(IS.get_unit_system(d), o), get_model_name(o),
    )
    df = DataFrame(natural, labels; copycols = false)
    DataFrames.insertcols!(df, 1, DATETIME_COL => ts)
    return df
end

function _read_frame(o::LoadedOutputs, d::IS.OutputDataset, start_time, len)
    axes = reverse(IS.get_dataset_axes(get_model(o), d))
    return _build_frame(o, d, _read_layout(o, d, axes, start_time, len)...)
end

# The full wide frame of `d`, read once per `o`. Callers copy before a change.
function _wide_frame(o::LoadedOutputs, d::IS.OutputDataset, ::Nothing, ::Nothing)
    return get!(() -> _read_frame(o, d, nothing, nothing), _get_wide_frames(o),
        IS.get_name(d))
end

# A window is sliced from the cached full frame, so the cache holds one frame per dataset.
function _wide_frame(o::LoadedOutputs, d::IS.OutputDataset, start_time, len)
    full = _wide_frame(o, d, nothing, nothing)
    return full[_window(full[!, DATETIME_COL], start_time, len), :]
end

"""
Read a named key from `o` as a wide `DataFrame`: `$DATETIME_COL` plus one column per
combination of rows of the dataset's one or two non-time axes, in natural units. The first
axis in the array that IS returns, which is the last of the dataset's axes, varies fastest.
A column name joins its row names with `__` in the order of the dataset's axes. A component
row is named by its column labels joined with `__`, a label row by its label, and an
aggregate row by its row label. Decision-model executions join into one time axis.
`key` holds the dataset name, e.g. `VariableName("ActivePowerVariable__ThermalStandard")`.
Throw `NoOutputError` when the model has no dataset of that name, and `ArgumentError` when
the dataset's `container` annotation does not match the kind of `key` or when `key` gives
qualifiers that differ from the dataset's.
"""
function read_key_wide(
    o::LoadedOutputs,
    key::AbstractNamedKey;
    start_time::Union{Nothing, DateTime} = nothing,
    len::Union{Int, Nothing} = nothing,
)
    return copy(_wide_frame(o, _find_dataset(o, key), start_time, len))
end
