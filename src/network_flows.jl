const NETWORK_FACTORS_ATTACHMENT = "network_factors"
const NETWORK_FACTORS_FORMAT = "power_network_factors"
const NETWORK_FACTORS_FORMAT_VERSION = 1

function _network_resolution(o::LoadedOutputs)
    settings = IS.get_settings(get_model(o))
    name = get_model_name(o)
    if !haskey(settings, "network_resolution")
        throw(ArgumentError("model $name has no network_resolution in its settings"))
    end
    _check_network_resolution(settings["network_resolution"], name)
    return
end

function _check_network_resolution(value::AbstractString, name::String)
    if value in ("area", "system")
        throw(
            ArgumentError(
                "model $name has network_resolution \"$value\": it has no branch flows, " *
                "so it has no network factors",
            ),
        )
    elseif value != "nodal"
        throw(
            ArgumentError(
                "model $name has network_resolution \"$value\", expected \"nodal\", " *
                "\"area\", or \"system\"",
            ),
        )
    end
    return
end

function _check_network_resolution(value, name::String)
    throw(
        ArgumentError(
            "model $name has network_resolution $(repr(value)), expected a string",
        ),
    )
end

function _check_attachment_format(a::IS.OutputAttachment, model_name::String)
    if IS.get_format(a) != NETWORK_FACTORS_FORMAT
        throw(
            ArgumentError(
                "model $model_name: attachment $(IS.get_name(a)) has format " *
                "\"$(IS.get_format(a))\", expected \"$NETWORK_FACTORS_FORMAT\"",
            ),
        )
    end
    if IS.get_format_version(a) != NETWORK_FACTORS_FORMAT_VERSION
        throw(
            ArgumentError(
                "model $model_name: attachment $(IS.get_name(a)) has format version " *
                "$(IS.get_format_version(a)), expected $NETWORK_FACTORS_FORMAT_VERSION",
            ),
        )
    end
    return
end

function _check_system_uuid(::Nothing, expected::Base.UUID, model_name::String)
    throw(
        ArgumentError(
            "model $model_name: the factor data holds no system UUID, expected $expected",
        ),
    )
end

function _check_system_uuid(factor_uuid::Base.UUID, expected::Base.UUID, model_name::String)
    if factor_uuid != expected
        throw(
            ArgumentError(
                "model $model_name: the factor data was built for system $factor_uuid, " *
                "but the system is $expected. Load the bundled system with " *
                "load_outputs(dir), or call PSY.set_system_uuid!(sys, $factor_uuid) " *
                "on a system known to be the same.",
            ),
        )
    end
    return
end

function _bus_number(sys::PSY.System, label::AbstractString, dataset::String)
    bus = PSY.get_component(PSY.ACBus, sys, label)
    if isnothing(bus)
        throw(
            ArgumentError(
                "dataset $dataset has bus label \"$label\", which names no ACBus of the system",
            ),
        )
    end
    return PSY.get_number(bus)
end

"""
Read the branch factors that the model of `o` carries in its `network_factors` attachment.

Throw `ArgumentError` when:
- the model settings have no `network_resolution`, or it is `"area"` or `"system"`;
- the model is nodal but declares no `network_factors` attachment;
- the attachment format or version is not `"power_network_factors"` version 1, or the factor
  data was built for a system other than the source system of the model or the system of `o`.

Branch flows use the static rating `PSY.get_rating(br, PSY.MVA)`. Time-varying ratings and
`rating_b`/`rating_c` are not supported.
"""
function load_network_factors(o::LoadedOutputs)
    model = get_model(o)
    name = get_model_name(o)
    _network_resolution(o)
    if !IS.has_attachment(model, NETWORK_FACTORS_ATTACHMENT)
        throw(
            ArgumentError(
                "model $name is nodal but declares no $NETWORK_FACTORS_ATTACHMENT " *
                "attachment. Producers write it only for static-topology PTDF models. " *
                "A DCP model writes its own branch flow datasets; read them with " *
                "read_component_output.",
            ),
        )
    end
    _check_attachment_format(IS.get_attachment(model, NETWORK_FACTORS_ATTACHMENT), name)
    factors = IS.open_attachment(
        PMC.read_branch_factors,
        get_reader(o),
        name,
        NETWORK_FACTORS_ATTACHMENT,
    )
    factor_uuid = PMC.get_system_uuid(PMC.get_core(factors))
    _check_system_uuid(factor_uuid, Base.UUID(IS.get_source_data_uuid(model)), name)
    _check_system_uuid(factor_uuid, PSY.get_system_uuid(IS.get_source_data(o)), name)
    return factors::PMC.BranchFactors
end

# The wide-frame cache is keyed by dataset name, and a dataset name holds no slash, so this
# key cannot collide with a dataset's frame.
const _NETWORK_FLOW_KEY = "/NetworkBranchFlow"

function _branch_label(comp::PSY.ACTransmission)
    return string(nameof(typeof(comp))) * PSY.COMPONENT_NAME_DELIMITER * PSY.get_name(comp)
end

function _leaf_label(comp::PSY.ACTransmission, winding::Int, model::String)
    if !iszero(winding)
        throw(
            ArgumentError(
                "model $model: $(_branch_label(comp)) has two terminals but the factors " *
                "give it winding $winding",
            ),
        )
    end
    return _branch_label(comp)
end

function _leaf_label(comp::PSY.ThreeWindingTransformer, winding::Int, model::String)
    if iszero(winding)
        throw(
            ArgumentError(
                "model $model: $(_branch_label(comp)) is a three-winding transformer " *
                "but the factors give it winding 0",
            ),
        )
    end
    return _branch_label(comp) * "__winding_$(winding)"
end

function _branch_by_id(sys::PSY.System)
    return Dict{Int, PSY.ACTransmission}(
        IS.get_id(c) => c for c in PSY.get_components(PSY.ACTransmission, sys)
    )
end

function _leaf_labels(
    ids::Vector{Int},
    windings::Vector{Int},
    by_id::Dict{Int, PSY.ACTransmission},
    model::String,
)
    labels = String[]
    seen = Set{Tuple{Int, Int}}()
    for (id, winding) in zip(ids, windings)
        if !haskey(by_id, id)
            throw(
                ArgumentError(
                    "model $model: the factor data has a branch row with id $id, " *
                    "which names no AC branch of the system",
                ),
            )
        end
        if (id, winding) in seen
            throw(
                ArgumentError(
                    "model $model: the factor data repeats the branch row " *
                    "(id $id, winding $winding)",
                ),
            )
        end
        push!(seen, (id, winding))
        push!(labels, _leaf_label(by_id[id], winding, model))
    end
    return labels
end

function _factor_labels(o::LoadedOutputs, factors::PMC.BranchFactors)
    return _leaf_labels(
        PMC.get_branch_ids(factors),
        PMC.get_branch_windings(factors),
        _branch_by_id(IS.get_source_data(o)),
        get_model_name(o),
    )
end

function _bus_list(numbers::Vector{Int})
    shown = join(first(numbers, 10), ", ")
    if length(numbers) > 10
        shown *= ", ... ($(length(numbers)) in all)"
    end
    return "[" * shown * "]"
end

function _check_bus_axis(
    factors::PMC.BranchFactors,
    bus_numbers::Vector{Int},
    model::String,
    dataset::String,
)
    axis = Set(PMC.get_bus_axis(factors))
    present = Set(bus_numbers)
    if present != axis
        throw(
            ArgumentError(
                "model $model: the buses of dataset $dataset differ from the bus axis of " *
                "the factor data. Missing from the dataset: " *
                "$(_bus_list(sort!(collect(setdiff(axis, present))))). " *
                "Not on the bus axis: $(_bus_list(sort!(collect(setdiff(present, axis))))).",
            ),
        )
    end
    return
end

# The DC shift injection `b·α` of each arc at each time, in system per unit. An arc whose
# angle `α` is a `PhaseShifterAngle` variable takes `b·α` at every time; every other arc keeps
# the shift the factor data stores.
function _shift_injections(
    o::LoadedOutputs,
    factors::PMC.BranchFactors,
    times::Vector{DateTime},
)
    datasets = _entry_datasets(get_model(o), "PhaseShifterAngle")
    isempty(datasets) && return nothing
    shifts = repeat(factors.shift_injection, 1, length(times))
    sys = IS.get_source_data(o)
    for d in datasets
        angles = _wide_frame(o, d, nothing, nothing)
        if angles[!, DATETIME_COL] != times
            throw(
                ArgumentError(
                    "model $(get_model_name(o)): the times of dataset $(IS.get_name(d)) " *
                    "differ from the times of the bus injections",
                ),
            )
        end
        component_type = _phase_shifter_type(IS.get_name(d))
        for label in names(angles)
            label == DATETIME_COL && continue
            branch = PSY.get_component(component_type, sys, label)
            if isnothing(branch)
                throw(
                    ArgumentError(
                        "model $(get_model_name(o)): dataset $(IS.get_name(d)) has the " *
                        "column \"$label\", which names no $(nameof(component_type)) of " *
                        "the system",
                    ),
                )
            end
            arc = PMC.get_branch_arc(factors, IS.get_id(branch))
            b = PMC.get_arc_susceptance(factors, arc)
            shifts[arc, :] .= b .* Vector{Float64}(angles[!, label])
        end
    end
    return shifts
end

# The type of the branches of a `PhaseShifterAngle__<type>` dataset.
function _phase_shifter_type(dataset::String)
    parts = split(dataset, "__")
    return getfield(PSY, Symbol(parts[2]))
end

function _compute_branch_flow_frame(o::LoadedOutputs)
    factors = load_network_factors(o)
    sys = IS.get_source_data(o)
    balance = _select_dataset(o, ExpressionName("ActivePowerBalance"), ["ACBus"])
    dataset = IS.get_name(balance)
    q = _wide_frame(o, balance, nothing, nothing)
    bus_labels = [l for l in names(q) if l != DATETIME_COL]
    bus_numbers = [_bus_number(sys, l, dataset) for l in bus_labels]
    _check_bus_axis(factors, bus_numbers, get_model_name(o), dataset)
    base = get_base_power(o)
    injections = permutedims(Matrix{Float64}(q[!, bus_labels])) ./ base
    shifts = _shift_injections(o, factors, Vector{DateTime}(q[!, DATETIME_COL]))
    flows =
        PMC.branch_flows(factors, bus_numbers, injections; shift_injections = shifts) .* base
    labels = _factor_labels(o, factors)
    df = DataFrame(permutedims(flows), labels; copycols = false)
    DataFrames.insertcols!(df, 1, DATETIME_COL => q[!, DATETIME_COL])
    return df
end

"""
Return `DATETIME_COL` plus one MW column per branch leaf of the factors of `o`, computed from
the `ActivePowerBalance` dataset on the `ACBus` component axis. A branch with a
`PhaseShifterAngle` dataset takes its shift from the angle at each time. A column is named
`_branch_label(comp)`, with a `__winding_k` suffix for a winding of a three-winding
transformer. Cached per `o`.
"""
function _branch_flow_frame(o::LoadedOutputs)
    return get!(() -> _compute_branch_flow_frame(o), _get_wide_frames(o), _NETWORK_FLOW_KEY)
end

const _BRANCH_REDUCTION_REASONS = Dict{Int, String}(
    PMC.BRANCH_REDUCTION_RADIAL => "RADIAL",
    PMC.BRANCH_REDUCTION_ZERO_IMPEDANCE => "ZERO_IMPEDANCE",
    PMC.BRANCH_REDUCTION_WARD => "WARD",
    PMC.BRANCH_REDUCTION_NOT_IN_NETWORK => "NOT_IN_NETWORK",
)

function _reduction_code(table::PMC.BranchReductionTable, comp::PSY.ACTransmission)
    return PMC.branch_reduction(table, IS.get_id(comp))
end

function _reduction_code(
    table::PMC.BranchReductionTable,
    comp::PSY.ThreeWindingTransformer,
    winding::Int,
)
    return PMC.branch_reduction(table, IS.get_id(comp), PMC.Winding(winding))
end

function _reason_string(code::Int, label::String, comp::PSY.ACTransmission)
    if !haskey(_BRANCH_REDUCTION_REASONS, code)
        detail = "reduction code $code"
        if code == PMC.BRANCH_REDUCTION_HAS_ARC
            detail = "reduction code HAS_ARC ($code)"
        end
        throw(
            ArgumentError(
                "$label ($(nameof(typeof(comp))) $(PSY.get_name(comp)), id $(IS.get_id(comp))) " *
                "has $detail but no flow column",
            ),
        )
    end
    return _BRANCH_REDUCTION_REASONS[code]
end

function _read_reduction_table(o::LoadedOutputs)
    return IS.open_attachment(
        PMC.read_branch_reductions,
        get_reader(o),
        get_model_name(o),
        NETWORK_FACTORS_ATTACHMENT,
    )::PMC.BranchReductionTable
end

"""
Reason code name of a branch that has no flow column. `table` holds the reductions of the
`network_factors` attachment.
"""
function _coverage_reason(
    table::PMC.BranchReductionTable,
    comp::PSY.ACTransmission,
)
    return _reason_string(_reduction_code(table, comp), _branch_label(comp), comp)
end

function _coverage_reason(o::LoadedOutputs, comp::PSY.ACTransmission)
    return _coverage_reason(_read_reduction_table(o), comp)
end

function _coverage_rows(
    labels::Set{String},
    table::PMC.BranchReductionTable,
    comp::PSY.ACTransmission,
)
    label = _branch_label(comp)
    reason = ""
    status = "computed"
    if !(label in labels)
        status = "reduced"
        reason = _coverage_reason(table, comp)
    end
    return [(string(nameof(typeof(comp))), PSY.get_name(comp), status, reason)]
end

function _coverage_rows(
    labels::Set{String},
    table::PMC.BranchReductionTable,
    comp::PSY.ThreeWindingTransformer,
)
    rows = Tuple{String, String, String, String}[]
    for k in 1:3
        label = _branch_label(comp) * "__winding_$k"
        status = "computed"
        reason = ""
        if !(label in labels)
            status = "reduced"
            reason = _reason_string(_reduction_code(table, comp, k), label, comp)
        end
        push!(
            rows,
            (string(nameof(typeof(comp))), PSY.get_name(comp) * "__winding_$k",
                status, reason),
        )
    end
    return rows
end

"""
Return a `DataFrame` with columns `type`, `name`, `status`, and `reason`: one row per AC
branch of the attached system, sorted by `(type, name)`. `status` is `"computed"` when
the factors of the model give the branch a flow column, else `"reduced"`, and `reason` names
the reduction that removed it (`"RADIAL"`, `"ZERO_IMPEDANCE"`, `"WARD"`, or
`"NOT_IN_NETWORK"`; `""` for a computed branch). A three-winding transformer has one row per
winding, named `<name>__winding_<k>`.

The function reads the factors and reductions of the model only; it does not read any dataset.
It throws `ArgumentError` when the model has no network factors (see
[`load_network_factors`](@ref)).
"""
function network_flow_coverage(o::LoadedOutputs)
    labels = Set{String}(_factor_labels(o, load_network_factors(o)))
    table = _read_reduction_table(o)
    rows = Tuple{String, String, String, String}[]
    for comp in PSY.get_components(PSY.ACTransmission, IS.get_source_data(o))
        append!(rows, _coverage_rows(labels, table, comp))
    end
    sort!(rows)
    return DataFrame(;
        type = String[r[1] for r in rows],
        name = String[r[2] for r in rows],
        status = String[r[3] for r in rows],
        reason = String[r[4] for r in rows],
    )
end

"""
Flow in MW of an AC branch, computed from the network factors of the model and the
`ActivePowerBalance` of its buses. Per-winding flows of a three-winding transformer are not
supported yet; the method throws `NoOutputError`.
"""
function _network_branch_flow(
    out::LoadedOutputs,
    comp::PSY.ACTransmission;
    start_time::Union{Nothing, DateTime} = nothing,
    len::Union{Int, Nothing} = nothing,
)
    frame = _branch_flow_frame(out)
    label = _branch_label(comp)
    if !hasproperty(frame, label)
        throw(
            NoOutputError(
                "$label has no row in the network factors of model " *
                "$(get_model_name(out)): reduction reason $(_coverage_reason(out, comp))",
            ),
        )
    end
    rows = _window(frame[!, DATETIME_COL], start_time, len)
    df = frame[rows, [DATETIME_COL, label]]
    DataFrames.rename!(df, label => PSY.get_name(comp))
    return df
end

function _no_network_metric(name::String, comp::PSY.Component)
    throw(
        NoOutputError(
            "$name is defined for AC branches, not for $(nameof(typeof(comp))) " *
            "$(PSY.get_name(comp))",
        ),
    )
end

function _no_winding_metric(name::String, comp::PSY.ThreeWindingTransformer)
    throw(
        NoOutputError(
            "$name does not support per-winding flows of the three-winding transformer " *
            "$(PSY.get_name(comp)) yet",
        ),
    )
    return
end

function _network_branch_flow(
    out::LoadedOutputs,
    comp::PSY.ThreeWindingTransformer;
    kwargs...,
)
    return _no_winding_metric("NetworkBranchFlow", comp)
end

function _network_branch_flow(out::IS.Outputs, comp::PSY.Component; kwargs...)
    return _no_network_metric("NetworkBranchFlow", comp)
end

_static_rating(comp::PSY.ACTransmission) = PSY.get_rating(comp, PSY.MVA)
_static_rating(comp::PSY.TwoWindingTransformer) =
    PSY.get_rating(PSY.get_circuit(comp), PSY.MVA)

function _violation_column(flow::DataFrame, comp::PSY.ACTransmission)
    rating = _static_rating(comp)
    name = PSY.get_name(comp)
    return DataFrame(
        DATETIME_COL => flow[!, DATETIME_COL],
        name => max.(0.0, abs.(flow[!, name]) .- rating),
    )
end

"""
Rating violation in MW of an AC branch: `max(0, |flow| - rating)` with the flow of
`_network_branch_flow` and the static rating `PSY.get_rating(comp, PSY.MVA)` (the circuit
rating for a two-winding transformer).
`rating_b`, `rating_c`, and time-varying ratings are not used. Per-winding violations of a
three-winding transformer are not supported yet; the method throws `NoOutputError`.
"""
function _rating_violation(
    out::LoadedOutputs,
    comp::PSY.ACTransmission;
    start_time::Union{Nothing, DateTime} = nothing,
    len::Union{Int, Nothing} = nothing,
)
    flow = _network_branch_flow(out, comp; start_time = start_time, len = len)
    return _violation_column(flow, comp)
end

function _rating_violation(
    out::LoadedOutputs,
    comp::PSY.ThreeWindingTransformer;
    kwargs...,
)
    return _no_winding_metric("RatingViolation", comp)
end

function _rating_violation(
    out::LoadedOutputs,
    comp::PSY.GenericArcImpedance;
    kwargs...,
)
    throw(
        NoOutputError(
            "RatingViolation is not defined for the GenericArcImpedance " *
            "$(PSY.get_name(comp)): it has no static rating",
        ),
    )
    return
end

function _rating_violation(out::IS.Outputs, comp::PSY.Component; kwargs...)
    return _no_network_metric("RatingViolation", comp)
end
