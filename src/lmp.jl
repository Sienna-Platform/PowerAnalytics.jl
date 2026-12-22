const _BALANCE_ENTRIES = ("SettlementBalanceConstraint", "CopperPlateBalanceConstraint")
const _LIMIT_ENTRIES = ("FlowRateConstraint", "InterfaceFlowLimit")
const _POST_CONTINGENCY_ENTRY = "PostContingencyFlowRateConstraint"
# The rows of a post-contingency flow, whose bounds the dual of `_POST_CONTINGENCY_ENTRY` prices.
const _POST_CONTINGENCY_FLOW_ENTRY = "PostContingencyBranchFlow"
# The qualifier that names the outage kind of a post-contingency row. The price formula
# includes branch contingencies only.
const _CONTINGENCY_QUALIFIER = "contingency"
const _BRANCH_CONTINGENCY = "branch"
const _GENERATOR_CONTINGENCY = "generator"
# Duals of rows that the price formula does not include. A binding one raises.
const _UNSUPPORTED_ENTRIES = ("OperationalFlowLimitConstraint",)
const _LMP_COMPONENTS = (:total, :energy, :congestion, :contingency)

# The wide-frame cache is keyed by dataset name, and a dataset name holds no slash, so these
# keys cannot collide with a dataset's frame.
const _LMP_ENERGY_KEY = "/LMP/Energy"
const _LMP_CONGESTION_KEY = "/LMP/Congestion"
const _LMP_CONTINGENCY_KEY = "/LMP/Contingency"

const _WINDINGS = Dict(
    "primary" => PMC.PRIMARY,
    "secondary" => PMC.SECONDARY,
    "tertiary" => PMC.TERTIARY,
)

# The model and dataset of a dual, named in error messages.
struct _DualSource
    model::String
    dataset::String
end

_DualSource(o::LoadedOutputs, d::IS.OutputDataset) =
    _DualSource(get_model_name(o), IS.get_name(d))

_where(source::_DualSource) = "model $(source.model), dataset $(source.dataset)"

# What pricing a dual row needs: the outputs, their factor data, and the branches and
# transmission interfaces of the system by id.
struct _PriceInputs
    outputs::LoadedOutputs
    factors::PMC.BranchFactors
    components::Dict{Int, PSY.Component}
end

_PriceInputs(o::LoadedOutputs) = _PriceInputs(o, load_network_factors(o))

function _PriceInputs(o::LoadedOutputs, factors::PMC.BranchFactors)
    sys = IS.get_source_data(o)
    components = Dict{Int, PSY.Component}()
    for c in PSY.get_components(PSY.Branch, sys)
        components[IS.get_id(c)] = c
    end
    for c in PSY.get_components(PSY.TransmissionInterface, sys)
        components[IS.get_id(c)] = c
    end
    return _PriceInputs(o, factors, components)
end

# A row of a limit dual and the flow it bounds. `column` is the column of the row in the wide
# frame of its dataset.
abstract type _LimitRow end

# A row on the flow of one arc of the factor data.
struct _ArcRow <: _LimitRow
    column::Int
    arc::Int
end

# A row on the flow of a transmission interface.
struct _InterfaceRow <: _LimitRow
    column::Int
    interface::PSY.TransmissionInterface
end

# A row on the flow of one arc after a registered outage.
struct _ContingencyRow
    column::Int
    outage::Int
    arc::Int
end

function _in_container(d::IS.OutputDataset, container::Type{<:AbstractNamedKey})
    return get(IS.get_annotations(d), "container", "") == _container_name(container)
end

function _dual_datasets(model::IS.OutputsModel, entry_types)
    return [
        d for d in IS.get_datasets(model) if
        _in_container(d, DualName) && IS.get_entry_type(d) in entry_types
    ]
end

# The datasets of the post-contingency flow expression of outages of kind `kind`.
function _post_contingency_flow_datasets(o::LoadedOutputs, kind::String)
    return [
        d for d in IS.get_datasets(get_model(o)) if
        _in_container(d, ExpressionName) &&
        IS.get_entry_type(d) == _POST_CONTINGENCY_FLOW_ENTRY &&
        get(IS.get_qualifiers(d), _CONTINGENCY_QUALIFIER, "") == kind
    ]
end

function _contingency_kind(o::LoadedOutputs, d::IS.OutputDataset)
    qualifiers = IS.get_qualifiers(d)
    kind = get(qualifiers, _CONTINGENCY_QUALIFIER, "")
    if !(kind in (_BRANCH_CONTINGENCY, _GENERATOR_CONTINGENCY))
        throw(
            ArgumentError(
                "$(_where(_DualSource(o, d))): the qualifier $_CONTINGENCY_QUALIFIER must " *
                "be $_BRANCH_CONTINGENCY or $_GENERATOR_CONTINGENCY. The qualifiers are " *
                "$(_qualifier_text(qualifiers)).",
            ),
        )
    end
    return kind
end

# The post-contingency dual datasets whose outage kind is `kind`.
function _post_contingency_datasets(o::LoadedOutputs, kind::String)
    return [
        d for d in _dual_datasets(get_model(o), (_POST_CONTINGENCY_ENTRY,)) if
        _contingency_kind(o, d) == kind
    ]
end

function _entries_text(entries::Vector{String})
    if isempty(entries)
        return "none"
    end
    return join(entries, " and ")
end

function _pick_balance_entry(model::String, entry_types::Vector{String})
    present = [e for e in _BALANCE_ENTRIES if e in entry_types]
    if length(present) != 1
        throw(
            ArgumentError(
                "model $model: the model needs exactly one balance dual, one of " *
                "$(join(_BALANCE_ENTRIES, ", ")). It has $(_entries_text(present)). " *
                "Request the dual of the balance constraint when you build the model.",
            ),
        )
    end
    return only(present)
end

function _balance_entry(o::LoadedOutputs)
    return _pick_balance_entry(
        get_model_name(o),
        unique!(
            String[
                IS.get_entry_type(d) for
                d in _dual_datasets(get_model(o), _BALANCE_ENTRIES)
            ],
        ),
    )
end

# The balance dual: one row per subnetwork, whose members are the buses of the subnetwork.
function _balance_rows(o::LoadedOutputs)
    entry = _balance_entry(o)
    return entry,
    _read_aggregate_rows(o, DualName(entry), SUBNETWORKS_AXIS, nothing, nothing)
end

_axis_data(o::LoadedOutputs, axis::IS.OutputAxis) =
    IS.read_axis_data(get_reader(o), get_model_name(o), IS.axis_name(axis))

_axes_text(axes) = join((IS.axis_name(a) for a in axes), ", ")

# The column of the wide frame that holds row `k` of a dataset with one non-time axis.
_frame_column(k::Int) = k + 1

# The column of the wide frame that holds row `i` of the first non-time axis and row `j` of
# the second, which has `n` rows. The second axis varies fastest, as `_column_names` orders it.
_frame_column(i::Int, j::Int, n::Int) = 1 + j + (i - 1) * n

# A dataset that is dense over two axes holds its fill value, NaN, at every step of a pair
# that has no row, except the `missing` steps of a skipped execution.
_is_fill(frame::DataFrame, column::Int) = all(isnan, skipmissing(frame[!, column]))

# The ids of the rows of the component axis `axis`: one row of the matrix per column of the
# axis, one column per row.
function _component_ids(
    o::LoadedOutputs,
    source::_DualSource,
    axis::IS.ComponentAxis,
    n_columns::Int,
)
    ids = IS.get_ids(_axis_data(o, axis))
    if size(ids, 1) != n_columns
        throw(
            ArgumentError(
                "$(_where(source)): the component axis $(IS.axis_name(axis)) has " *
                "$(size(ids, 1)) columns, but a row of this dual has $n_columns",
            ),
        )
    end
    return ids
end

function _component(p::_PriceInputs, source::_DualSource, id::Integer)
    if !haskey(p.components, id)
        throw(
            ArgumentError(
                "$(_where(source)): the row id $id names no branch or transmission " *
                "interface of the system",
            ),
        )
    end
    return p.components[id]
end

function _arc_text(factors::PMC.BranchFactors, arcs)
    axis = PMC.get_arc_axis(PMC.get_core(factors))
    return "[" * join((string(axis[a]) for a in sort!(collect(arcs))), ", ") * "]"
end

# The arc of the branch `id`, which has two terminals.
function _branch_arc(factors::PMC.BranchFactors, source::_DualSource, id::Integer)
    if PMC.has_branch(factors, id)
        return PMC.get_branch_arc(factors, id)
    end
    if any(w -> PMC.has_branch(factors, id, w), instances(PMC.Winding))
        throw(
            ArgumentError(
                "$(_where(source)): the row of id $id is a three-winding transformer " *
                "without a winding, so it bounds no one arc",
            ),
        )
    end
    throw(
        ArgumentError(
            "$(_where(source)): the branch with id $id has no row in the factor data, so " *
            "its dual cannot be priced. A network reduction removed it, or it is not in " *
            "service.",
        ),
    )
end

# The arc of the winding `label` of the three-winding transformer `id`.
function _winding_arc(
    factors::PMC.BranchFactors,
    source::_DualSource,
    id::Integer,
    label::AbstractString,
)
    if !haskey(_WINDINGS, label)
        throw(
            ArgumentError(
                "$(_where(source)): the winding label \"$label\" of id $id is not one of " *
                "$(join(sort!(collect(keys(_WINDINGS))), ", "))",
            ),
        )
    end
    winding = _WINDINGS[label]
    if !PMC.has_branch(factors, id, winding)
        throw(
            ArgumentError(
                "$(_where(source)): the $label winding of the transformer with id $id " *
                "has no row in the factor data, so its dual cannot be priced",
            ),
        )
    end
    return PMC.get_branch_arc(factors, id, winding)
end

# The arcs a member of an aggregate row can lie on: its own, or one per winding of a
# three-winding transformer, since a winding stands for its transformer.
function _member_arcs(factors::PMC.BranchFactors, id::Integer)
    if PMC.has_branch(factors, id)
        return Set{Int}([PMC.get_branch_arc(factors, id)])
    end
    return Set{Int}(
        PMC.get_branch_arc(factors, id, w) for
        w in instances(PMC.Winding) if PMC.has_branch(factors, id, w)
    )
end

# The one arc of the members `ids` of the aggregate row `label`: a parallel group or a series
# chain carries one flow.
function _aggregate_arc(
    factors::PMC.BranchFactors,
    source::_DualSource,
    label::AbstractString,
    ids::AbstractVector{<:Integer},
)
    if isempty(ids)
        throw(ArgumentError("$(_where(source)), row \"$label\": the row has no members"))
    end
    common = _member_arcs(factors, first(ids))
    for id in ids
        intersect!(common, _member_arcs(factors, id))
    end
    if length(common) != 1
        members = join(
            ("id $id on $(_arc_text(factors, _member_arcs(factors, id)))" for id in ids),
            ", ",
        )
        throw(
            ArgumentError(
                "$(_where(source)), row \"$label\": the members do not lie on one arc of " *
                "the factor data, so the row bounds no one flow. Members: $members",
            ),
        )
    end
    return only(common)
end

function _registered_outage(factors::PMC.BranchFactors, source::_DualSource, id::Integer)
    if !PMC.has_registered_outage(factors, id)
        throw(
            ArgumentError(
                "$(_where(source)): the row names outage $id, which the factor data does " *
                "not register",
            ),
        )
    end
    return Int(id)
end

function _registered_contingency(
    factors::PMC.BranchFactors,
    source::_DualSource,
    id::Int,
)
    contingency = PMC.registered_contingency(factors, id)
    if PMC.is_islanding(contingency) && PMC.has_dist_slack(factors)
        throw(
            ArgumentError(
                "$(_where(source)): outage $id splits the network into islands and the " *
                "factor data holds a distributed slack, so its rows cannot be priced",
            ),
        )
    end
    return contingency
end

# LIMIT ROWS: a component axis of branches or interfaces, the `branch_aggregates` axis, or a
# component axis of three-winding transformers by a label axis of their windings.
function _push_limit_rows!(
    ::Vector{_LimitRow},
    ::_PriceInputs,
    source::_DualSource,
    ::DataFrame,
    axes::IS.OutputAxis...,
)
    throw(
        ArgumentError(
            "$(_where(source)): a limit dual on the axes $(_axes_text(axes)) cannot be " *
            "priced. A limit dual has one row per branch or interface, per " *
            "$BRANCH_AGGREGATES_AXIS row, or per winding of a three-winding transformer.",
        ),
    )
end

function _push_limit_rows!(
    rows::Vector{_LimitRow},
    p::_PriceInputs,
    source::_DualSource,
    ::DataFrame,
    axis::IS.ComponentAxis,
)
    ids = _component_ids(p.outputs, source, axis, 1)
    for k in axes(ids, 2)
        _push_limit_row!(
            rows,
            p,
            source,
            _frame_column(k),
            _component(p, source, ids[1, k]),
        )
    end
    return
end

function _push_limit_rows!(
    rows::Vector{_LimitRow},
    p::_PriceInputs,
    source::_DualSource,
    ::DataFrame,
    axis::IS.AggregateAxis,
)
    data = _axis_data(p.outputs, axis)
    for (k, label) in enumerate(IS.get_labels(data))
        arc = _aggregate_arc(p.factors, source, label, IS.get_member_ids(data, k))
        push!(rows, _ArcRow(_frame_column(k), arc))
    end
    return
end

function _push_limit_rows!(
    rows::Vector{_LimitRow},
    p::_PriceInputs,
    source::_DualSource,
    frame::DataFrame,
    axis::IS.ComponentAxis,
    windings::IS.LabelAxis,
)
    ids = _component_ids(p.outputs, source, axis, 1)
    labels = IS.get_labels(windings)
    for i in axes(ids, 2), (j, label) in enumerate(labels)
        column = _frame_column(i, j, length(labels))
        _is_fill(frame, column) && continue
        push!(rows, _ArcRow(column, _winding_arc(p.factors, source, ids[1, i], label)))
    end
    return
end

# The limit of a branch that is not an AC branch, such as a DC line, has no load in its
# right-hand side, so its dual adds nothing to the prices.
_push_limit_row!(
    ::Vector{_LimitRow},
    ::_PriceInputs,
    ::_DualSource,
    ::Int,
    ::PSY.Component,
) =
    nothing

function _push_limit_row!(
    rows::Vector{_LimitRow},
    p::_PriceInputs,
    source::_DualSource,
    column::Int,
    branch::PSY.ACTransmission,
)
    push!(rows, _ArcRow(column, _branch_arc(p.factors, source, IS.get_id(branch))))
    return
end

function _push_limit_row!(
    rows::Vector{_LimitRow},
    ::_PriceInputs,
    ::_DualSource,
    column::Int,
    interface::PSY.TransmissionInterface,
)
    push!(rows, _InterfaceRow(column, interface))
    return
end

# BRANCH-CONTINGENCY ROWS: a component axis of (outage, branch) pairs, an outage component axis
# by the `branch_aggregates` axis, or a component axis of (outage, three-winding transformer)
# pairs by a label axis of the windings. Each pair holds the outage first.
function _push_contingency_rows!(
    ::Vector{_ContingencyRow},
    ::_PriceInputs,
    source::_DualSource,
    ::DataFrame,
    axes::IS.OutputAxis...,
)
    throw(
        ArgumentError(
            "$(_where(source)): a branch-contingency dual on the axes $(_axes_text(axes)) " *
            "cannot be priced. A branch-contingency dual has one row per outage and branch, " *
            "per outage and $BRANCH_AGGREGATES_AXIS row, or per outage and winding of a " *
            "three-winding transformer.",
        ),
    )
end

function _push_contingency_rows!(
    rows::Vector{_ContingencyRow},
    p::_PriceInputs,
    source::_DualSource,
    ::DataFrame,
    axis::IS.ComponentAxis,
)
    ids = _component_ids(p.outputs, source, axis, 2)
    for k in axes(ids, 2)
        outage = _registered_outage(p.factors, source, ids[1, k])
        arc = _branch_arc(p.factors, source, ids[2, k])
        push!(rows, _ContingencyRow(_frame_column(k), outage, arc))
    end
    return
end

function _push_contingency_rows!(
    rows::Vector{_ContingencyRow},
    p::_PriceInputs,
    source::_DualSource,
    frame::DataFrame,
    axis::IS.ComponentAxis,
    aggregates::IS.AggregateAxis,
)
    ids = _component_ids(p.outputs, source, axis, 1)
    data = _axis_data(p.outputs, aggregates)
    labels = IS.get_labels(data)
    arcs = [
        _aggregate_arc(p.factors, source, label, IS.get_member_ids(data, j)) for
        (j, label) in enumerate(labels)
    ]
    for i in axes(ids, 2)
        outage = _registered_outage(p.factors, source, ids[1, i])
        for j in eachindex(labels)
            column = _frame_column(i, j, length(labels))
            _is_fill(frame, column) && continue
            push!(rows, _ContingencyRow(column, outage, arcs[j]))
        end
    end
    return
end

function _push_contingency_rows!(
    rows::Vector{_ContingencyRow},
    p::_PriceInputs,
    source::_DualSource,
    frame::DataFrame,
    axis::IS.ComponentAxis,
    windings::IS.LabelAxis,
)
    ids = _component_ids(p.outputs, source, axis, 2)
    labels = IS.get_labels(windings)
    for i in axes(ids, 2)
        outage = _registered_outage(p.factors, source, ids[1, i])
        for (j, label) in enumerate(labels)
            column = _frame_column(i, j, length(labels))
            _is_fill(frame, column) && continue
            arc = _winding_arc(p.factors, source, ids[2, i], label)
            push!(rows, _ContingencyRow(column, outage, arc))
        end
    end
    return
end

# The shift factors of the flow a row bounds, in the order of the bus axis.
_factor_row(p::_PriceInputs, ::_DualSource, row::_ArcRow, ::Dict) =
    PMC.arc_ptdf_row(p.factors, row.arc)

function _factor_row(p::_PriceInputs, source::_DualSource, row::_InterfaceRow, ::Dict)
    return _interface_row(p, source, row.interface)
end

function _factor_row(
    p::_PriceInputs,
    source::_DualSource,
    row::_ContingencyRow,
    contingencies::Dict{Int, PMC.RegisteredContingency},
)
    contingency = get!(contingencies, row.outage) do
        _registered_contingency(p.factors, source, row.outage)
    end
    return PMC.post_contingency_arc_row(p.factors, row.arc, contingency)
end

_check_row_live(::Vector{Float64}, ::_DualSource, ::_LimitRow, ::String) = nothing

# An outage that removes the monitored branch, or leaves no bus able to carry its flow,
# gives a zero row, so a dual on it cannot come from a solved model.
function _check_row_live(
    factors::Vector{Float64},
    source::_DualSource,
    row::_ContingencyRow,
    label::String,
)
    if all(iszero, factors)
        throw(
            ArgumentError(
                "$(_where(source)), row $label: the row has a dual but a zero shift factor " *
                "row under outage $(row.outage): the outage removes the branch, or no bus " *
                "can carry its flow",
            ),
        )
    end
    return
end

function _interface_row(
    p::_PriceInputs,
    source::_DualSource,
    interface::PSY.TransmissionInterface,
)
    directions = PSY.get_direction_mapping(interface)
    if isempty(directions)
        throw(
            ArgumentError(
                "$(_where(source)): interface \"$(PSY.get_name(interface))\" has no " *
                "direction mapping, so its dual cannot be priced",
            ),
        )
    end
    row = zeros(length(PMC.get_bus_axis(p.factors)))
    sys = IS.get_source_data(p.outputs)
    for member in PSY.get_contributing_devices(sys, interface)
        _add_interface_member!(row, p.factors, source, interface, directions, member)
    end
    return row
end

function _add_interface_member!(
    row::Vector{Float64},
    factors::PMC.BranchFactors,
    source::_DualSource,
    interface::PSY.TransmissionInterface,
    directions::AbstractDict,
    branch::PSY.ACTransmission,
)
    name = PSY.get_name(branch)
    if !haskey(directions, name)
        throw(
            ArgumentError(
                "$(_where(source)): interface \"$(PSY.get_name(interface))\" has no " *
                "direction for its member \"$name\", so its dual cannot be priced",
            ),
        )
    end
    id = IS.get_id(branch)
    _branch_arc(factors, source, id)
    row .+= directions[name] .* PMC.branch_ptdf_row(factors, id)
    return
end

function _add_interface_member!(
    ::Vector{Float64},
    ::PMC.BranchFactors,
    source::_DualSource,
    interface::PSY.TransmissionInterface,
    ::AbstractDict,
    member::PSY.Component,
)
    throw(
        ArgumentError(
            "$(_where(source)): interface \"$(PSY.get_name(interface))\" has the member " *
            "$(nameof(typeof(member))) \"$(PSY.get_name(member))\", which is not an AC " *
            "branch, so its flow has no row in the factor data",
        ),
    )
end

# The duals of the row in `column`, with zero at the `missing` steps, whose prices the callers
# set to `missing`. Every row of a dataset holds a dual at every other step.
function _row_duals(source::_DualSource, frame::DataFrame, column::Int)
    mu = coalesce.(frame[!, column], 0.0)
    if any(isnan, mu)
        throw(
            ArgumentError(
                "$(_where(source)), row $(names(frame)[column]): the dual has NaN values. " *
                "Prices need every dual of a row.",
            ),
        )
    end
    return mu
end

# The full wide frame of the dual `d`, which must have the time steps `times`.
function _dual_frame(o::LoadedOutputs, d::IS.OutputDataset, source::_DualSource, times)
    frame = _wide_frame(o, d, nothing, nothing)
    if frame[!, DATETIME_COL] != times
        throw(
            ArgumentError(
                "$(_where(source)): the dual has $(DataFrames.nrow(frame)) time steps " *
                "that differ from the $(length(times)) steps of the balance dual",
            ),
        )
    end
    return frame
end

# Add the shift factor row of each row of `rows`, times its dual, to `prices`.
function _add_rows!(
    prices::Matrix{Float64},
    p::_PriceInputs,
    source::_DualSource,
    frame::DataFrame,
    rows::Vector,
    contingencies::Dict{Int, PMC.RegisteredContingency},
)
    for row in rows
        mu = _row_duals(source, frame, row.column)
        all(iszero, mu) && continue
        factors = _factor_row(p, source, row, contingencies)
        _check_row_live(factors, source, row, names(frame)[row.column])
        for t in eachindex(mu)
            @views prices[:, t] .+= mu[t] .* factors
        end
    end
    return
end

# Throw for a nonzero dual in `datasets`, whose rows the prices leave out; `reason` says why.
# A row whose duals are all zero adds nothing to any price. Mark in `absent` the steps whose
# duals are `missing`, which cannot be checked.
function _check_zero_duals!(
    absent::BitVector,
    o::LoadedOutputs,
    datasets,
    times,
    reason::String,
)
    for d in datasets
        source = _DualSource(o, d)
        frame = _dual_frame(o, d, source, times)
        absent .|= _absent_rows(frame)
        for column in 2:DataFrames.ncol(frame)
            if any(x -> !isnan(x) && !iszero(x), skipmissing(frame[!, column]))
                throw(
                    ArgumentError(
                        "$(_where(source)), row $(names(frame)[column]): the model has a " *
                        "binding $(IS.get_entry_type(d)) row. $reason",
                    ),
                )
            end
        end
    end
    return
end

function _check_no_unsupported_duals!(absent::BitVector, o::LoadedOutputs, times)
    _check_zero_duals!(
        absent,
        o,
        _dual_datasets(get_model(o), _UNSUPPORTED_ENTRIES),
        times,
        "Prices with operational limit rows are not supported.",
    )
    return
end

function _check_no_generator_contingency_duals!(absent::BitVector, o::LoadedOutputs, times)
    _check_zero_duals!(
        absent,
        o,
        _post_contingency_datasets(o, _GENERATOR_CONTINGENCY),
        times,
        "Generator-contingency rows are not priced.",
    )
    return
end

# A model with generator-contingency rows must hold their duals, or the prices omit the rows
# that bind.
function _check_generator_contingency_duals_present(o::LoadedOutputs)
    flows = _post_contingency_flow_datasets(o, _GENERATOR_CONTINGENCY)
    if !isempty(flows) && isempty(_post_contingency_datasets(o, _GENERATOR_CONTINGENCY))
        throw(
            ArgumentError(
                "model $(get_model_name(o)): the model has generator-contingency rows " *
                "(datasets $(join((IS.get_name(d) for d in flows), ", "))) but no " *
                "$_POST_CONTINGENCY_ENTRY dual with the qualifier " *
                "$_CONTINGENCY_QUALIFIER = $_GENERATOR_CONTINGENCY. Request the dual on " *
                "the DeviceModel of each monitored branch type when you build the model; " *
                "without it the prices omit the binding generator-contingency rows.",
            ),
        )
    end
    return
end

# A factor file that registers outages was built for a model with branch-contingency rows, so
# the model must hold their duals.
function _check_post_contingency_duals_present(o::LoadedOutputs, factors::PMC.BranchFactors)
    if !isempty(PMC.registered_outage_ids(factors)) &&
       isempty(_post_contingency_datasets(o, _BRANCH_CONTINGENCY))
        throw(
            ArgumentError(
                "model $(get_model_name(o)): the factor data registers outages, but the " *
                "model has no $_POST_CONTINGENCY_ENTRY dual with the qualifier " *
                "$_CONTINGENCY_QUALIFIER = $_BRANCH_CONTINGENCY. Request it when you " *
                "build the model; without it the prices omit the post-contingency rows.",
            ),
        )
    end
    return
end

# Congestion (USD/MWh) by bus-axis position and time step: the sum over limit rows of the
# shift factor row times the lower and upper bound duals. Mark in `absent` the steps where a
# dual is `missing`; their values are not prices.
function _congestion_matrix!(absent::BitVector, p::_PriceInputs, times)
    o = p.outputs
    model = get_model(o)
    datasets = _dual_datasets(model, _LIMIT_ENTRIES)
    if isempty(datasets)
        throw(
            ArgumentError(
                "model $(get_model_name(o)) has no dual of $(join(_LIMIT_ENTRIES, " or ")). " *
                "Request the duals of the branch limits when you build the model.",
            ),
        )
    end
    _check_no_unsupported_duals!(absent, o, times)
    _check_post_contingency_duals_present(o, p.factors)
    congestion = zeros(length(PMC.get_bus_axis(p.factors)), length(times))
    contingencies = Dict{Int, PMC.RegisteredContingency}()
    for d in datasets
        source = _DualSource(o, d)
        frame = _dual_frame(o, d, source, times)
        absent .|= _absent_rows(frame)
        rows = _LimitRow[]
        _push_limit_rows!(rows, p, source, frame, _row_axes(model, d)...)
        _add_rows!(congestion, p, source, frame, rows, contingencies)
    end
    return congestion
end

# Contingency congestion (USD/MWh) by bus-axis position and time step: the sum over the
# branch-contingency rows of their shift factor row times the lower and upper bound duals. Mark
# in `absent` the steps where a dual is `missing`; their values are not prices.
function _contingency_matrix!(absent::BitVector, p::_PriceInputs, times)
    o = p.outputs
    model = get_model(o)
    _check_generator_contingency_duals_present(o)
    _check_no_generator_contingency_duals!(absent, o, times)
    _check_post_contingency_duals_present(o, p.factors)
    contingency = zeros(length(PMC.get_bus_axis(p.factors)), length(times))
    contingencies = Dict{Int, PMC.RegisteredContingency}()
    for d in _post_contingency_datasets(o, _BRANCH_CONTINGENCY)
        source = _DualSource(o, d)
        frame = _dual_frame(o, d, source, times)
        absent .|= _absent_rows(frame)
        rows = _ContingencyRow[]
        _push_contingency_rows!(rows, p, source, frame, _row_axes(model, d)...)
        _add_rows!(contingency, p, source, frame, rows, contingencies)
    end
    return contingency
end

function _factor_buses(o::LoadedOutputs, factors::PMC.BranchFactors)
    sys = IS.get_source_data(o)
    buses = PSY.ACBus[]
    for number in PMC.get_bus_axis(factors)
        bus = PSY.get_bus(sys, number)
        if isnothing(bus)
            throw(
                ArgumentError(
                    "model $(get_model_name(o)): the factor data has bus $number, " *
                    "which is not a bus of the system",
                ),
            )
        end
        push!(buses, bus)
    end
    return buses
end

# The balance dual (USD/MWh) by bus and time step: each bus takes the row of its subnetwork.
function _energy_matrix(
    o::LoadedOutputs,
    entry::String,
    balance::NamedTuple,
    buses::Vector{PSY.ACBus},
)
    row_of = Dict{Int64, String}()
    for (label, ids) in balance.members, id in ids
        if haskey(row_of, id)
            throw(
                ArgumentError(
                    "model $(get_model_name(o)): the bus with id $id is a member of the " *
                    "$entry rows $(row_of[id]) and $label",
                ),
            )
        end
        row_of[id] = label
    end
    energy = zeros(length(buses), DataFrames.nrow(balance.frame))
    for (i, bus) in enumerate(buses)
        id = IS.get_id(bus)
        if !haskey(row_of, id)
            rows = join(sort!(collect(keys(balance.members))), ", ")
            throw(
                ArgumentError(
                    "model $(get_model_name(o)): bus $(PSY.get_name(bus)) (number " *
                    "$(PSY.get_number(bus)), id $id) of the factor data is a member of no " *
                    "$entry row. The rows are $rows.",
                ),
            )
        end
        label = row_of[id]
        d = _find_dataset(o, balance.datasets[label])
        source = _DualSource(o, d)
        energy[i, :] .= _row_duals(
            source, balance.frame, DataFrames.columnindex(balance.frame, label),
        )
    end
    return energy
end

# The prices `values`, by bus and time step, as a wide frame that is `missing` at the steps
# marked in `absent`.
function _bus_frame(
    times,
    values::Matrix{Float64},
    absent::BitVector,
    buses::Vector{PSY.ACBus},
)
    prices = _with_missing(values, findall(absent))
    df = DataFrame(permutedims(prices), PSY.get_name.(buses); copycols = false)
    DataFrames.insertcols!(df, 1, DATETIME_COL => times)
    return df
end

function _energy_frame(o::LoadedOutputs, factors::PMC.BranchFactors)
    entry, balance = _balance_rows(o)
    buses = _factor_buses(o, factors)
    values = _energy_matrix(o, entry, balance, buses)
    frame = balance.frame
    return _bus_frame(frame[!, DATETIME_COL], values, _absent_rows(frame), buses)
end

function _price_frame(o::LoadedOutputs, factors::PMC.BranchFactors, matrix!::Function)
    p = _PriceInputs(o, factors)
    balance = last(_balance_rows(o)).frame
    times = balance[!, DATETIME_COL]
    absent = _absent_rows(balance)
    values = matrix!(absent, p, times)
    return _bus_frame(times, values, absent, _factor_buses(o, p.factors))
end

# The cache key and the builder of each part of the total.
const _LMP_PARTS = (
    energy = (_LMP_ENERGY_KEY, _energy_frame),
    congestion = (_LMP_CONGESTION_KEY, (o, f) -> _price_frame(o, f, _congestion_matrix!)),
    contingency = (
        _LMP_CONTINGENCY_KEY,
        (o, f) -> _price_frame(o, f, _contingency_matrix!),
    ),
)

# Part `component` of the prices, built from the factor data that `factors()` returns
# when the part is not cached.
function _lmp_part(o::LoadedOutputs, component::Symbol, factors::Function)
    key, build = _LMP_PARTS[component]
    return get!(() -> build(o, factors()), _get_wide_frames(o), key)
end

"""
Read the locational marginal prices of the model of `o` in USD/MWh, as a wide `DataFrame`:
`$DATETIME_COL` plus one column per bus of the factor data, in the order of its bus axis,
named by the bus name.

`component` selects the part:
- `:total` (default): energy plus congestion plus contingency;
- `:energy`: the balance dual of the subnetwork of each bus. It reads no limit duals;
- `:congestion`: the sum over the limit rows of the shift factor row of the flow each bounds
  times its dual;
- `:contingency`: the same sum over the branch-contingency rows. Each row uses the shift
  factors of the network after its outage. It is zero when the model has no such rows.

The balance dual has one row per subnetwork on the `$SUBNETWORKS_AXIS` aggregate axis. A limit
dual has one row per branch or transmission interface on a component axis, per parallel group
or series chain on the `$BRANCH_AGGREGATES_AXIS` aggregate axis, or per winding of a
three-winding transformer. The `$_CONTINGENCY_QUALIFIER` qualifier of a post-contingency dual
names its outage kind, `$_BRANCH_CONTINGENCY` or `$_GENERATOR_CONTINGENCY`. A branch-contingency
dual has one row per pair of an outage and a monitored branch, parallel group, series chain,
or winding; a pair with no row holds the fill value NaN and is skipped. Generator-contingency
rows are not priced: the model must hold their duals, and the duals must be zero, so that they
add nothing to any price. Rows are
matched to the factor data by the ids of their components and members, never by their labels.
The members of a parallel group or series chain must lie on one arc. Every limit and
branch-contingency dataset counts, whatever its `bound` qualifier, so both bounds of a limit
add their duals.

A stored dual is in USD per per-unit power per hour. The read divides it by the base power,
so the prices are USD/MWh at any resolution. Prices
are at the reference bus of the factor data, so congestion is zero there unless the factor
data holds a distributed slack. Duals keep the sign the solver gave them. The limit duals of
a branch that is not an AC branch, such as a DC line, add nothing, since no load is in the
right-hand side of their rows.

A part is `missing` at every bus at the steps where a dual it reads is `missing`, such as those
of a skipped execution, and the total is `missing` where a part is.

The model must hold the balance dual and the duals of its branch limits, and must request the
duals of every branch type whose limits can bind: a limit without a stored dual is not priced,
and nothing detects its absence. Throw `ArgumentError` for a binding operational limit, a NaN
dual on a row, a row whose branch or winding has no row in the factor data, a parallel group
or series chain whose members lie on no one arc, a branch-contingency row of an outage the
factor data does not register, a binding branch-contingency row with a zero shift factor row,
a binding generator-contingency row, generator-contingency rows without their dual, a
post-contingency dual whose `$_CONTINGENCY_QUALIFIER`
qualifier names neither kind, a dual on axes no row layout above describes, or factor data
that registers outages without branch-contingency duals. The checks of the limit duals apply
to `:congestion` and `:total`, those of the post-contingency rows to `:contingency` and
`:total`; the checks of the `$_CONTINGENCY_QUALIFIER` qualifier and for registered outages
without duals apply to every part but `:energy`. A window (`start_time`, `len`) slices the
full-horizon result, which is computed once per `o` for each part.

See also: [`load_network_factors`](@ref)
"""
function read_lmp(
    o::LoadedOutputs;
    component::Symbol = :total,
    start_time::Union{Nothing, DateTime} = nothing,
    len::Union{Int, Nothing} = nothing,
)
    if !(component in _LMP_COMPONENTS)
        throw(
            ArgumentError(
                "unknown LMP component :$component. Use :total, :energy, :congestion or " *
                ":contingency",
            ),
        )
    end
    loaded = Dict{Symbol, PMC.BranchFactors}()
    factors = () -> get!(() -> load_network_factors(o), loaded, :factors)
    if component == :total
        full = copy(_lmp_part(o, :energy, factors))
        congestion = _lmp_part(o, :congestion, factors)
        contingency = _lmp_part(o, :contingency, factors)
        for label in names(full)[2:end]
            price = full[!, label] .+ congestion[!, label] .+ contingency[!, label]
            full[!, label] = _float_values(price)
        end
    else
        full = _lmp_part(o, component, factors)
    end
    rows = _window(full[!, DATETIME_COL], start_time, len)
    return full[rows, :]
end
