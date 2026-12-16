const FIXTURE_BASE_POWER = 100.0
const FIXTURE_START = Dates.DateTime(2024, 1, 1)
const FIXTURE_DATASET_OFFSETS = Dict(
    "ActivePowerVariable" => 0.0,
    "ProductionCostExpression" => 0.25,
    "VoltageMagnitude" => 0.5,
    "ActivePowerTimeSeriesParameter" => 0.75,
    "NodalBalanceConstraint" => 0.875,
    "FlowRateConstraint" => 0.0625,
    "PowerAboveMinimumVariable" => 0.125,
)

# Container, quantity kind, unit system, and natural units of each fixture entry type.
const FIXTURE_ENTRY_UNITS = Dict(
    "ActivePowerVariable" => ("variables", "ActivePower", IS.SU, ""),
    "ProductionCostExpression" => ("expressions", "Money", IS.NU, "\$"),
    "VoltageMagnitude" => ("aux_variables", "Voltage", IS.CU, ""),
    "NodalBalanceConstraint" => ("duals", "CostPerEnergy", IS.SU, ""),
    "ActivePowerTimeSeriesParameter" => ("parameters", "ActivePower", IS.SU, ""),
    "FlowRateConstraint" => ("duals", "CostPerEnergy", IS.SU, ""),
    "PowerAboveMinimumVariable" => ("variables", "ActivePower", IS.SU, ""),
)

function _error_message(f)
    try
        f()
    catch e
        return sprint(showerror, e)
    end
    return ""
end

function _fixture_value(name::String, e::Int, c::Int, h::Int)
    return 10000.0 * e + 100.0 * c + h + FIXTURE_DATASET_OFFSETS[name]
end

function _fixture_labels(sys::PSY.System, ::Type{T}) where {T <: PSY.Component}
    return sort!(String[PSY.get_name(c) for c in PSY.get_components(T, sys)])
end

function _fixture_axis_data(
    sys::PSY.System,
    ::Type{T},
    labels::Vector{String},
) where {T <: PSY.Component}
    ids = Int64[IS.get_id(PSY.get_component(T, sys, name)) for name in labels]
    return IS.AxisData(reshape(ids, 1, :), reshape(labels, 1, :))
end

# The sorted labels of a fixture axis. Subset `north` holds the first `(n - 1) ÷ 2` labels
# and `south` the labels after them but the last, so the last label is in neither subset.
function _fixture_subset_labels(labels::Vector{String}, subset::String)
    k = div(length(labels) - 1, 2)
    if isempty(subset)
        return labels
    elseif subset == "north"
        return labels[1:k]
    elseif subset == "south"
        return labels[(k + 1):(end - 1)]
    end
    throw(ArgumentError("the fixture has no subset $subset"))
end

function _fixture_subset_suffix(subset::String)
    if isempty(subset)
        return ""
    end
    return "__" * subset
end

# One dataset of the fixture. Its cells are `sign` times the fixture values of `entry_type`.
function _fixture_dataset(
    entry_type::String,
    ::Type{C};
    subset::String = "",
    suffix::String = "",
    qualifiers::Dict{String, String} = Dict{String, String}(),
    sign::Float64 = 1.0,
) where {C <: PSY.Component}
    return (
        name = string(entry_type, "__", nameof(C), _fixture_subset_suffix(subset), suffix),
        entry_type = entry_type,
        axis_key = (C, subset),
        qualifiers = qualifiers,
        sign = sign,
    )
end

function _fixture_datasets(with_bounds::Bool, with_subsets::Bool)
    datasets = [
        _fixture_dataset("ActivePowerVariable", PSY.ThermalStandard),
        _fixture_dataset("ProductionCostExpression", PSY.ThermalStandard),
        _fixture_dataset("VoltageMagnitude", PSY.ACBus),
        _fixture_dataset("NodalBalanceConstraint", PSY.ACBus),
        _fixture_dataset("ActivePowerTimeSeriesParameter", PSY.PowerLoad),
    ]
    if with_bounds
        push!(
            datasets,
            _fixture_dataset(
                "FlowRateConstraint", PSY.Line;
                suffix = "__lb", qualifiers = Dict("bound" => "lower"), sign = -1.0,
            ),
            _fixture_dataset(
                "FlowRateConstraint", PSY.Line;
                suffix = "__ub", qualifiers = Dict("bound" => "upper"),
            ),
        )
    end
    if with_subsets
        push!(
            datasets,
            _fixture_dataset(
                "PowerAboveMinimumVariable", PSY.ThermalStandard; subset = "north",
            ),
            _fixture_dataset(
                "PowerAboveMinimumVariable", PSY.ThermalStandard;
                subset = "south", sign = -1.0,
            ),
        )
    end
    return datasets
end

function _fixture_descriptor(dataset, axes::Vector{IS.OutputAxis})
    container, kind, unit_system, natural_units = FIXTURE_ENTRY_UNITS[dataset.entry_type]
    return IS.dataset_descriptor(
        dataset.name,
        dataset.entry_type,
        axes;
        quantity_kind = kind,
        unit_system = unit_system,
        natural_units = natural_units,
        qualifiers = dataset.qualifiers,
        annotations = Dict("container" => container),
    )
end

"""
    write_synthetic_outputs(dir, sys; model_type = "decision", executions = 2, horizon = 4,
        interval_steps = 2, status = :success, models = ["model"], with_base_power = true,
        nan_execution = 0, with_bounds = false, with_subsets = false) -> dir

Write a small outputs artifact for `sys` into `dir`, and the bundle of `sys` beside it.
Every model holds these datasets, each named `<entry type>__<component type>` and annotated
with its container:

| Entry type | Component type | Units | Container |
|---|---|---|---|
| `ActivePowerVariable` | `ThermalStandard` | SU, `ActivePower` | `variables` |
| `ProductionCostExpression` | `ThermalStandard` | NU, `Money` | `expressions` |
| `VoltageMagnitude` | `ACBus` | CU, `Voltage` | `aux_variables` |
| `NodalBalanceConstraint` | `ACBus` | SU, `CostPerEnergy` | `duals` |
| `ActivePowerTimeSeriesParameter` | `PowerLoad` | SU, `ActivePower` | `parameters` |

and the table `optimizer_stats` (`execution` i64, `objective` f64, one row per execution).
The settings hold `base_power = FIXTURE_BASE_POWER`. Component labels are sorted names.
`with_bounds = true` adds the `FlowRateConstraint` duals `FlowRateConstraint__Line__lb`
(qualifiers `bound = lower`) and `FlowRateConstraint__Line__ub` (`bound = upper`) on `Line`,
both SU `CostPerEnergy`.
`with_subsets = true` adds `PowerAboveMinimumVariable__ThermalStandard__north` and
`PowerAboveMinimumVariable__ThermalStandard__south` (SU `ActivePower`, no qualifiers) on the
`ThermalStandard` subset axes `north` and `south` that `_fixture_subset_labels` gives; the
last `ThermalStandard` label is in neither.

`model_type = "decision"`: axes `[execution, component, horizon]`, or `[execution,
component]` when `horizon == 1`. Execution `e` starts at `2024-01-01 + (e - 1) *
interval_steps` hours. `model_type = "emulation"`: axes `[time, component]`, `horizon`
time steps of one hour, and `executions` is ignored.

Cell values: `10000e + 100c + h + offset`. `e` is the execution (1-based), `c` the position
of the label, `h` the horizon or time step (1-based). The offset is 0.0 for
`ActivePowerVariable`, 0.25 for `ProductionCostExpression`, 0.5 for `VoltageMagnitude`,
0.75 for `ActivePowerTimeSeriesParameter`, 0.875 for `NodalBalanceConstraint`, 0.0625
for `FlowRateConstraint`, and 0.125 for `PowerAboveMinimumVariable`. The `lb` dual holds the
negated values of the `ub` dual, and the `south` dataset the negated values of the `north`
one; `c` counts within the subset.
The system must hold at least one `PowerLoad`.
For emulation `e` is 1. Table values: `execution = 1:executions`, `objective = 1000.0 * e`.

`with_base_power = false` leaves `base_power` out of the settings. `nan_execution = e` writes every
execution but `e` and leaves the document RUNNING, so execution `e` reads back as the HDF5
fill value (`NaN`).

`status` is `:success`, `:failed`, or `:running`. `:running` leaves the document as the
writer first wrote it.
"""
function write_synthetic_outputs(
    dir::AbstractString,
    sys::PSY.System;
    model_type::String = "decision",
    executions::Int = 2,
    horizon::Int = 4,
    interval_steps::Int = 2,
    status::Symbol = :success,
    models::Vector{String} = ["model"],
    with_base_power::Bool = true,
    nan_execution::Int = 0,
    with_bounds::Bool = false,
    with_subsets::Bool = false,
)
    start = FIXTURE_START
    hour = Dates.Hour(1)
    uuid = string(PSY.get_system_uuid(sys))
    bundle = "system-$uuid"
    is_decision = model_type == "decision"
    n_exec = executions
    if !is_decision
        n_exec = 1
    end
    datasets = _fixture_datasets(with_bounds, with_subsets)
    axis_keys = unique(d.axis_key for d in datasets)
    labels = Dict(
        (C, subset) => _fixture_subset_labels(_fixture_labels(sys, C), subset) for
        (C, subset) in axis_keys
    )
    component_axes = Dict(
        (C, subset) => IS.ComponentAxis(
            [IS.ComponentAxisColumn(string(nameof(C)))],
            length(labels[(C, subset)]), subset,
        ) for (C, subset) in axis_keys
    )
    lead = IS.OutputAxis[]
    if is_decision
        push!(lead, IS.ExecutionAxis(start, interval_steps * hour, executions))
    else
        push!(lead, IS.TimeAxis(start, hour, horizon))
    end
    tail = IS.OutputAxis[]
    if is_decision && horizon > 1
        push!(tail, IS.HorizonAxis(hour, horizon))
    end
    table = IS.OutputTable(
        "optimizer_stats", n_exec,
        [IS.OutputColumn("execution", "i64"), IS.OutputColumn("objective", "f64")],
    )
    doc_models = IS.OutputsModel[]
    axis_data = Dict{Tuple{String, String}, IS.AxisData}()
    for name in models
        descriptors = IS.OutputDataset[
            _fixture_descriptor(
                d, IS.OutputAxis[lead..., component_axes[d.axis_key], tail...],
            ) for d in datasets
        ]
        settings = Dict{String, Any}()
        if with_base_power
            settings["base_power"] = FIXTURE_BASE_POWER
        end
        push!(
            doc_models,
            IS.OutputsModel(;
                name = name, model_type = model_type, source_data_uuid = uuid,
                supports_realized_values_post_calculation = false,
                settings = settings,
                axes = IS.OutputAxis[
                    lead...,
                    (component_axes[k] for k in axis_keys)...,
                    tail...,
                ],
                datasets = descriptors, tables = [table],
            ),
        )
        for (C, subset) in axis_keys
            axis_data[(name, IS.axis_name(component_axes[(C, subset)]))] =
                _fixture_axis_data(sys, C, labels[(C, subset)])
        end
    end
    producer = IS.ProducerInfo("PowerOperationsModels", "0.1.0", "julia $VERSION")
    doc = IS.OutputsDocument("single", producer, Dict(uuid => bundle), doc_models)
    w = IS.open_outputs_writer(dir, doc; axis_data = axis_data)
    for name in models
        for d in datasets
            value = (e, c, h) -> d.sign * _fixture_value(d.entry_type, e, c, h)
            n = length(labels[d.axis_key])
            if is_decision && horizon > 1
                vals = [value(e, c, h) for h in 1:horizon, c in 1:n, e in 1:executions]
            elseif is_decision
                vals = [value(e, c, 1) for c in 1:n, e in 1:executions]
            else
                vals = [value(1, c, t) for c in 1:n, t in 1:horizon]
            end
            if nan_execution > 0
                is_decision || throw(
                    ArgumentError("nan_execution needs a decision model, got $model_type"),
                )
                for e in 1:executions
                    if e != nan_execution
                        IS.write_execution!(w, name, d.name, _execution_slice(vals, e), e)
                    end
                end
            else
                IS.write_values!(w, name, d.name, vals)
            end
        end
        IS.write_table!(
            w, name, "optimizer_stats",
            (execution = collect(1:n_exec), objective = [1000.0 * e for e in 1:n_exec]),
        )
    end
    PSY.to_file(sys, joinpath(dir, bundle))
    if nan_execution > 0
        status = :running
    end
    write_status!(w, Val(status))
    return dir
end

function _execution_slice(vals::AbstractArray{<:Any, 3}, e::Int)
    return vals[:, :, e]
end

function _execution_slice(vals::AbstractArray{<:Any, 2}, e::Int)
    return vals[:, e]
end

function write_status!(w::IS.OutputsWriter, ::Val{:success})
    IS.finalize!(w; status = IS.Simulation.RunStatus.SUCCESSFULLY_FINALIZED)
    return
end

function write_status!(w::IS.OutputsWriter, ::Val{:failed})
    IS.finalize!(w; status = IS.Simulation.RunStatus.FAILED)
    return
end

function write_status!(w::IS.OutputsWriter, ::Val{:running})
    # IS has no public way to leave an artifact RUNNING, so close the file directly.
    flush(w)
    close(w.file)
    return
end
