module OutputsFixtureKeys
import InfrastructureSystems as IS
import InfrastructureOptimizationModels as IOM

struct ActivePowerVariable <: IOM.VariableType end
IOM.output_unit_system(::Type{ActivePowerVariable}) = IS.SU
IOM.quantity_kind(::Type{ActivePowerVariable}) = "ActivePower"

struct ProductionCostExpression <: IOM.ExpressionType end
IOM.output_unit_system(::Type{ProductionCostExpression}) = IS.NU
IOM.quantity_kind(::Type{ProductionCostExpression}) = "Money"
IOM.natural_units(::Type{ProductionCostExpression}) = "\$"

struct ActivePowerTimeSeriesParameter <: IOM.TimeSeriesParameter end
IOM.output_unit_system(::Type{ActivePowerTimeSeriesParameter}) = IS.SU
IOM.quantity_kind(::Type{ActivePowerTimeSeriesParameter}) = "ActivePower"

struct NodalBalanceConstraint <: IOM.ConstraintType end
IOM.output_unit_system(::Type{NodalBalanceConstraint}) = IS.SU
IOM.quantity_kind(::Type{NodalBalanceConstraint}) = "CostPerEnergy"

struct PostContingencyFlowRateConstraint <: IOM.ConstraintType end
IOM.output_unit_system(::Type{PostContingencyFlowRateConstraint}) = IS.SU
IOM.quantity_kind(::Type{PostContingencyFlowRateConstraint}) = "CostPerEnergy"

struct VoltageMagnitude <: IOM.AuxVariableType end
IOM.output_unit_system(::Type{VoltageMagnitude}) = IS.CU
IOM.quantity_kind(::Type{VoltageMagnitude}) = "Voltage"

struct PhaseShifterAngle <: IOM.VariableType end
IOM.output_unit_system(::Type{PhaseShifterAngle}) = IS.NU
IOM.quantity_kind(::Type{PhaseShifterAngle}) = "Angle"
IOM.natural_units(::Type{PhaseShifterAngle}) = "rad"
end

const FIXTURE_BASE_POWER = 100.0
const FIXTURE_START = Dates.DateTime(2024, 1, 1)
const FIXTURE_DATASET_OFFSETS = Dict(
    "ActivePowerVariable" => 0.0,
    "ProductionCostExpression" => 0.25,
    "VoltageMagnitude" => 0.5,
    "ActivePowerTimeSeriesParameter" => 0.75,
    "PhaseShifterAngle" => 0.0,
    "NodalBalanceConstraint" => 0.875,
    "PostContingencyFlowRateConstraint" => 0.9375,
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

"""
    write_synthetic_outputs(dir, sys; model_type = "decision", executions = 2, horizon = 4,
        interval_steps = 2, status = :success, models = ["model"], settings = Dict(),
        with_phase_shifter_angle = false, attachments = []) -> dir

Write a small outputs artifact for `sys` into `dir`, and the bundle of `sys` beside it.
Every model holds the datasets `ActivePowerVariable` and `ProductionCostExpression` on
`ThermalStandard`, `VoltageMagnitude` and `NodalBalanceConstraint` (SU, `CostPerEnergy`,
container `duals`) on `ACBus`, `ActivePowerTimeSeriesParameter` (SU,
`ActivePower`, container `parameters`) on `PowerLoad`, and the table `optimizer_stats`
(`execution` i64, `objective` f64, one row per execution). The settings hold
`base_power = FIXTURE_BASE_POWER`. Component labels are sorted names.

`model_type = "decision"`: axes `[execution, component, horizon]`, or `[execution,
component]` when `horizon == 1`. Execution `e` starts at `2024-01-01 + (e - 1) *
interval_steps` hours. `model_type = "emulation"`: axes `[time, component]`, `horizon`
time steps of one hour, and `executions` is ignored.

Cell values: `10000e + 100c + h + offset`. `e` is the execution (1-based), `c` the position
of the label, `h` the horizon or time step (1-based). The offset is 0.0 for
`ActivePowerVariable`, 0.25 for `ProductionCostExpression`, 0.5 for `VoltageMagnitude`,
0.75 for `ActivePowerTimeSeriesParameter`, 0.875 for `NodalBalanceConstraint`. The system must hold at least one `PowerLoad`.
For emulation `e` is 1. Table values: `execution = 1:executions`, `objective = 1000.0 * e`.

`settings` is merged into the settings of each model after `base_power`.
`with_phase_shifter_angle = true` adds a `PhaseShifterAngle` dataset (NU, `Angle`) on the
`ACBus` axis. `with_post_contingency = true` adds a `PostContingencyFlowRateConstraint` dual
dataset (SU, `CostPerEnergy`, offset 0.9375) on the `ACBus` axis. `attachments` is declared in each model; the writer writes each one as an
empty group.

`with_base_power = false` leaves `base_power` out of the settings. `with_network_resolution = false` leaves `network_resolution` out. `nan_execution = e` writes every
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
    with_network_resolution::Bool = true,
    nan_execution::Int = 0,
    settings::Dict{String, Any} = Dict{String, Any}(),
    with_phase_shifter_angle::Bool = false,
    with_post_contingency::Bool = false,
    attachments::Vector{IS.OutputAttachment} = IS.OutputAttachment[],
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
    thermal = _fixture_labels(sys, PSY.ThermalStandard)
    buses = _fixture_labels(sys, PSY.ACBus)
    loads = _fixture_labels(sys, PSY.PowerLoad)
    thermal_axis =
        IS.ComponentAxis([IS.ComponentAxisColumn("ThermalStandard", true)], length(thermal))
    bus_axis = IS.ComponentAxis([IS.ComponentAxisColumn("ACBus", true)], length(buses))
    load_axis =
        IS.ComponentAxis([IS.ComponentAxisColumn("PowerLoad", true)], length(loads))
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
    key_types = [
        (
            OutputsFixtureKeys.ActivePowerVariable,
            PSY.ThermalStandard,
            thermal_axis,
            thermal,
        ),
        (
            OutputsFixtureKeys.ProductionCostExpression,
            PSY.ThermalStandard,
            thermal_axis,
            thermal,
        ),
        (OutputsFixtureKeys.VoltageMagnitude, PSY.ACBus, bus_axis, buses),
        (OutputsFixtureKeys.NodalBalanceConstraint, PSY.ACBus, bus_axis, buses),
        (
            OutputsFixtureKeys.ActivePowerTimeSeriesParameter,
            PSY.PowerLoad,
            load_axis,
            loads,
        ),
    ]
    if with_phase_shifter_angle
        push!(key_types, (OutputsFixtureKeys.PhaseShifterAngle, PSY.ACBus, bus_axis, buses))
    end
    if with_post_contingency
        push!(
            key_types,
            (OutputsFixtureKeys.PostContingencyFlowRateConstraint, PSY.ACBus, bus_axis, buses),
        )
    end
    table = IS.OutputTable(
        "optimizer_stats", n_exec,
        [IS.OutputColumn("execution", "i64"), IS.OutputColumn("objective", "f64")],
    )
    doc_models = IS.OutputsModel[]
    axis_data = Dict{Tuple{String, String}, IS.AxisData}()
    for name in models
        datasets = IS.OutputDataset[]
        for (T, C, caxis, _) in key_types
            push!(
                datasets,
                IOM._dataset_descriptor(
                    T,
                    string(nameof(C)),
                    "",
                    IS.OutputAxis[lead..., caxis, tail...],
                ),
            )
        end
        model_settings = Dict{String, Any}()
        if with_base_power
            model_settings["base_power"] = FIXTURE_BASE_POWER
        end
        if with_network_resolution
            model_settings["network_resolution"] = "nodal"
        end
        merge!(model_settings, settings)
        push!(
            doc_models,
            IS.OutputsModel(;
                name = name, model_type = model_type, source_data_uuid = uuid,
                supports_realized_values_post_calculation = false,
                settings = model_settings,
                attachments = attachments,
                axes = IS.OutputAxis[lead..., thermal_axis, bus_axis, load_axis, tail...],
                datasets = datasets, tables = [table],
            ),
        )
        axis_data[(name, IS.axis_name(thermal_axis))] =
            _fixture_axis_data(sys, PSY.ThermalStandard, thermal)
        axis_data[(name, IS.axis_name(bus_axis))] =
            _fixture_axis_data(sys, PSY.ACBus, buses)
        axis_data[(name, IS.axis_name(load_axis))] =
            _fixture_axis_data(sys, PSY.PowerLoad, loads)
    end
    producer = IS.ProducerInfo("PowerOperationsModels", "0.1.0", "julia $VERSION")
    doc = IS.OutputsDocument("single", producer, Dict(uuid => bundle), doc_models)
    w = IS.open_outputs_writer(dir, doc; axis_data = axis_data)
    for name in models
        for (T, C, _, labels) in key_types
            vname = string(nameof(T))
            key = (vname, string(nameof(C)), "")
            n = length(labels)
            if is_decision && horizon > 1
                vals = [
                    _fixture_value(vname, e, c, h) for h in 1:horizon, c in 1:n,
                    e in 1:executions
                ]
            elseif is_decision
                vals = [_fixture_value(vname, e, c, 1) for c in 1:n, e in 1:executions]
            else
                vals = [_fixture_value(vname, 1, c, t) for c in 1:n, t in 1:horizon]
            end
            if nan_execution > 0
                is_decision || throw(
                    ArgumentError("nan_execution needs a decision model, got $model_type"),
                )
                for e in 1:executions
                    if e != nan_execution
                        IS.write_execution!(w, name, key, _execution_slice(vals, e), e)
                    end
                end
            else
                IS.write_values!(w, name, key, vals)
            end
        end
        IS.write_table!(
            w, name, "optimizer_stats",
            (execution = collect(1:n_exec), objective = [1000.0 * e for e in 1:n_exec]),
        )
        for attachment in attachments
            IS.write_attachment!(Returns(nothing), w, name, IS.get_name(attachment))
        end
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
