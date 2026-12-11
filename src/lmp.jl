const _BALANCE_ENTRIES = ("SettlementBalanceConstraint", "CopperPlateBalanceConstraint")
const _LIMIT_ENTRIES = ("FlowRateConstraint", "InterfaceFlowLimit")
const _POST_CONTINGENCY_ENTRY = "PostContingencyFlowRateConstraint"
# Duals of rows that the price formula does not include. A binding one raises.
const _UNSUPPORTED_ENTRIES = (_POST_CONTINGENCY_ENTRY, "OperationalFlowLimitConstraint")
const _LMP_COMPONENTS = (:total, :energy, :congestion, :contingency)

# No dataset has these names, so the keys cannot collide with a dataset key.
const _LMP_ENERGY_KEY = ("LMP", "Energy", "")
const _LMP_CONGESTION_KEY = ("LMP", "Congestion", "")

function _dual_datasets(model::IS.OutputsModel, entry_types)
    return [
        d for d in IS.get_datasets(model) if
        IS.get_container(d) == "duals" && IS.get_entry_type(d) in entry_types
    ]
end

function _pick_balance_entry(entry_types::Vector{String})
    present = [e for e in _BALANCE_ENTRIES if e in entry_types]
    if length(present) != 1
        throw(
            ArgumentError(
                "the model needs exactly one balance dual, one of " *
                "$(join(_BALANCE_ENTRIES, ", ")). It has " *
                (isempty(present) ? "none" : join(present, " and ")) *
                ". Request the dual of the balance constraint when you build the model.",
            ),
        )
    end
    return only(present)
end

function _balance_entry(model::IS.OutputsModel)
    return _pick_balance_entry(
        unique!(String[IS.get_entry_type(d) for d in _dual_datasets(model, _BALANCE_ENTRIES)]),
    )
end

# The balance dual is one value per time step, in USD/MWh.
function _energy_price(o::LoadedOutputs)
    entry = _balance_entry(get_model(o))
    frame = _wide_frame(o, _find_dataset(o, entry * COMPONENT_NAME_DELIMITER * "System"),
        nothing, nothing)
    if DataFrames.ncol(frame) != 2
        throw(
            ArgumentError(
                "model $(get_model_name(o)): the $entry dual has " *
                "$(DataFrames.ncol(frame) - 1) columns, but a system balance has one",
            ),
        )
    end
    return frame
end

function _check_finite(frame::DataFrame, dataset::String, model::String)
    for label in names(frame)[2:end]
        if any(isnan, frame[!, label])
            throw(
                ArgumentError(
                    "model $model: the dual $label of dataset $dataset has NaN values. " *
                    "Prices need every dual to be written.",
                ),
            )
        end
    end
    return
end

function _check_no_unsupported_duals(o::LoadedOutputs)
    for d in _dual_datasets(get_model(o), _UNSUPPORTED_ENTRIES)
        frame = _wide_frame(o, d, nothing, nothing)
        _check_finite(frame, IS.dataset_name(d), get_model_name(o))
        for label in names(frame)[2:end]
            if any(!iszero, frame[!, label])
                throw(
                    ArgumentError(
                        "model $(get_model_name(o)) has a binding $(IS.get_entry_type(d)) " *
                        "row ($label in $(IS.dataset_name(d))). Prices with " *
                        "post-contingency or operational limit rows are not supported.",
                    ),
                )
            end
        end
    end
    return
end

# A factor file that registers outages was built for a model with post-contingency rows, so
# the model must hold their duals.
function _check_post_contingency_duals_present(o::LoadedOutputs, factors::PMC.BranchFactors)
    if !isempty(PMC.registered_outage_ids(factors)) &&
       isempty(_dual_datasets(get_model(o), (_POST_CONTINGENCY_ENTRY,)))
        throw(
            ArgumentError(
                "model $(get_model_name(o)): the factor data registers outages, but the " *
                "model has no $_POST_CONTINGENCY_ENTRY dual. Request it when you build " *
                "the model; without it the prices omit the post-contingency rows.",
            ),
        )
    end
    return
end

# Limit duals of devices that are not AC branches (such as DC ties) add no shift factor row.
function _is_ac_branch_type(name::String)
    sym = Symbol(name)
    return !isdefined(PSY, sym) ||
           !(getfield(PSY, sym) isa Type) ||
           getfield(PSY, sym) <: PSY.ACTransmission
end

function _interface_row(
    factors::PMC.BranchFactors,
    o::LoadedOutputs,
    label::String,
)
    sys = IS.get_source_data(o)
    interface = PSY.get_component(PSY.TransmissionInterface, sys, label)
    if isnothing(interface)
        throw(
            ArgumentError(
                "model $(get_model_name(o)): the limit label \"$label\" names no " *
                "TransmissionInterface of the system",
            ),
        )
    end
    directions = PSY.get_direction_mapping(interface)
    contributing = String[PSY.get_name(b) for b in PSY.get_contributing_devices(sys, interface)]
    if isempty(directions) || !issubset(contributing, keys(directions))
        throw(
            ArgumentError(
                "model $(get_model_name(o)): interface \"$label\" has no direction for " *
                "every contributing branch, so its dual cannot be priced",
            ),
        )
    end
    row = zeros(length(PMC.get_bus_axis(factors)))
    for (member, direction) in directions
        branch = PSY.get_component(PSY.ACTransmission, sys, member)
        if isnothing(branch) || branch isa PSY.ThreeWindingTransformer
            throw(
                ArgumentError(
                    "model $(get_model_name(o)): interface \"$label\" has the member " *
                    "\"$member\", which is not a branch with two terminals",
                ),
            )
        end
        try
            row .+= direction .* PMC.branch_ptdf_row(factors, IS.get_id(branch))
        catch e
            e isa ErrorException || rethrow()
            throw(
                ArgumentError(
                    "model $(get_model_name(o)): interface \"$label\" has the member " *
                    "\"$member\", which has no row in the factor data",
                ),
            )
        end
    end
    return row
end

# The shift factors of the flow a limit dual belongs to, in the order of the bus axis.
function _limit_row(
    factors::PMC.BranchFactors,
    o::LoadedOutputs,
    entry_type::String,
    component_type::String,
    label::String,
)
    if entry_type == "InterfaceFlowLimit"
        return _interface_row(factors, o, label)
    end
    arc = try
        PMC.get_branch_arc(factors, component_type, label)
    catch e
        e isa ErrorException || rethrow()
        throw(
            ArgumentError(
                "model $(get_model_name(o)): the limit label \"$label\" of $entry_type " *
                "names no $component_type in the factor data, so its dual cannot be priced",
            ),
        )
    end
    return PMC.arc_ptdf_row(factors, arc)
end

# Congestion (USD/MWh) by bus-axis position and time step: the sum over limit rows of the
# shift factor row times the lower and upper bound duals.
function _congestion_matrix(o::LoadedOutputs, n_times::Int)
    datasets = _dual_datasets(get_model(o), _LIMIT_ENTRIES)
    if isempty(datasets)
        throw(
            ArgumentError(
                "model $(get_model_name(o)) has no dual of $(join(_LIMIT_ENTRIES, " or ")). " *
                "Request the duals of the branch limits when you build the model.",
            ),
        )
    end
    _check_no_unsupported_duals(o)
    factors = load_network_factors(o)
    _check_post_contingency_duals_present(o, factors)
    congestion = zeros(length(PMC.get_bus_axis(factors)), n_times)
    for d in datasets
        if IS.get_entry_type(d) == "FlowRateConstraint" &&
           !_is_ac_branch_type(IS.get_component_type(d))
            continue
        end
        frame = _wide_frame(o, d, nothing, nothing)
        _check_finite(frame, IS.dataset_name(d), get_model_name(o))
        if DataFrames.nrow(frame) != n_times
            throw(
                ArgumentError(
                    "model $(get_model_name(o)): dataset $(IS.dataset_name(d)) has " *
                    "$(DataFrames.nrow(frame)) time steps, but the balance dual has $n_times",
                ),
            )
        end
        for label in names(frame)[2:end]
            mu = frame[!, label]
            all(iszero, mu) && continue
            row = _limit_row(
                factors, o, IS.get_entry_type(d), IS.get_component_type(d), label,
            )
            congestion .+= row * mu'
        end
    end
    return congestion
end

function _bus_label(o::LoadedOutputs, sys::PSY.System, number::Int)
    bus = PSY.get_bus(sys, number)
    if isnothing(bus)
        throw(
            ArgumentError(
                "model $(get_model_name(o)): the factor data has bus $number, " *
                "which is not a bus of the system",
            ),
        )
    end
    return PSY.get_name(bus)
end

function _bus_labels(o::LoadedOutputs, factors::PMC.BranchFactors)
    sys = IS.get_source_data(o)
    return String[_bus_label(o, sys, n) for n in PMC.get_bus_axis(factors)]
end

function _bus_frame(times, values::Matrix{Float64}, labels::Vector{String})
    df = DataFrame(permutedims(values), labels; copycols = false)
    DataFrames.insertcols!(df, 1, DATETIME_COL => times)
    return df
end

function _energy_frame(o::LoadedOutputs)
    price = _energy_price(o)
    labels = _bus_labels(o, load_network_factors(o))
    values = repeat(permutedims(Vector{Float64}(price[!, 2])), length(labels), 1)
    return _bus_frame(price[!, DATETIME_COL], values, labels)
end

function _congestion_frame(o::LoadedOutputs)
    price = _energy_price(o)
    labels = _bus_labels(o, load_network_factors(o))
    values = _congestion_matrix(o, DataFrames.nrow(price))
    return _bus_frame(price[!, DATETIME_COL], values, labels)
end

function _lmp_part(o::LoadedOutputs, key, build)
    return get!(() -> build(o), _get_wide_frames(o), key)
end

"""
Read the locational marginal prices of the model of `o` in USD/MWh, as a wide `DataFrame`:
`$DATETIME_COL` plus one column per bus of the factor data, named by the bus label.

`component` selects the part:
- `:total` (default): energy plus congestion;
- `:energy`: the balance dual, the same in every column. It reads no limit duals;
- `:congestion`: the sum over binding limit rows of the shift factor row times the dual.
`:contingency` is not supported.

Prices are at the reference bus of the factor data, so congestion is zero there unless the
factor data holds a distributed slack. Duals keep the
sign the solver gave them. The model must hold the balance dual and the duals of its branch
limits. A binding row that cannot be priced raises `ArgumentError`, as does a model with a
binding post-contingency or operational limit, a NaN dual, or factor data that registers outages
without their duals (these checks apply to `:congestion` and `:total`). A window (`start_time`, `len`) slices the full-horizon result,
which is computed once per `o` for each part.

See also: [`load_network_factors`](@ref)
"""
function read_lmp(
    o::LoadedOutputs;
    component::Symbol = :total,
    start_time::Union{Nothing, DateTime} = nothing,
    len::Union{Int, Nothing} = nothing,
)
    if component == :contingency
        throw(ArgumentError("the contingency part of the LMP is not supported"))
    elseif !(component in _LMP_COMPONENTS)
        throw(
            ArgumentError(
                "unknown LMP component :$component. Use :total, :energy or :congestion",
            ),
        )
    end
    full = if component == :energy
        _lmp_part(o, _LMP_ENERGY_KEY, _energy_frame)
    elseif component == :congestion
        _lmp_part(o, _LMP_CONGESTION_KEY, _congestion_frame)
    else
        energy = _lmp_part(o, _LMP_ENERGY_KEY, _energy_frame)
        congestion = _lmp_part(o, _LMP_CONGESTION_KEY, _congestion_frame)
        total = copy(energy)
        for label in names(total)[2:end]
            total[!, label] .+= congestion[!, label]
        end
        total
    end
    rows = _window(full[!, DATETIME_COL], start_time, len)
    return full[rows, :]
end
