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
    "PhaseShifterAngle" => 0.0,
    "TimeDurationOn" => 0.375,
    "StartUpCostExpression" => 0.3125,
    "ShutDownCostExpression" => 0.4375,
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
    "PhaseShifterAngle" => ("variables", "Angle", IS.NU, "rad"),
    "TimeDurationOn" => ("aux_variables", "Dimensionless", IS.NU, "1"),
    "StartUpCostExpression" => ("expressions", "Money", IS.NU, "USD"),
    "ShutDownCostExpression" => ("expressions", "Money", IS.NU, "USD"),
)

# The name and dtype of each column of `optimizer_stats`.
const FIXTURE_STATS_COLUMNS = [
    ("execution", "i64"), ("detailed_stats", "bool"), ("objective_value", "f64"),
    ("termination_status", "i64"), ("primal_status", "i64"), ("dual_status", "i64"),
    ("solver_solve_time", "f64"), ("result_count", "i64"), ("has_values", "bool"),
    ("has_duals", "bool"), ("objective_bound", "f64"), ("relative_gap", "f64"),
    ("dual_objective_value", "f64"), ("solve_time", "f64"),
    ("barrier_iterations", "f64"),
    ("simplex_iterations", "f64"), ("node_count", "f64"), ("timed_solve_time", "f64"),
    ("timed_calculate_aux_variables", "f64"), ("timed_calculate_dual_variables", "f64"),
    ("solve_bytes_alloc", "f64"), ("sec_in_gc", "f64"),
]

function _fixture_stats_table(n_rows::Int)
    columns =
        [IS.OutputColumn(name, dtype) for (name, dtype) in FIXTURE_STATS_COLUMNS]
    return IS.OutputTable("optimizer_stats", n_rows, columns)
end

_fixture_blank_column(::Val{:bool}, n::Int) = fill(true, n)
_fixture_blank_column(::Val{:i64}, n::Int) = zeros(Int, n)
_fixture_blank_column(::Val{:f64}, n::Int) = zeros(n)

# The rows of `optimizer_stats` at `positions`, one vector per column.
function _fixture_stats_rows(positions::UnitRange{Int}, skipped::Vector{Int})
    n = length(positions)
    blank = NamedTuple(
        Symbol(name) => _fixture_blank_column(Val(Symbol(dtype)), n) for
        (name, dtype) in FIXTURE_STATS_COLUMNS
    )
    values = (
        execution = collect(positions),
        objective_value = 1000.0 .* positions,
        solve_time = 10.0 .* positions,
        solve_bytes_alloc = 1.0e6 .* positions,
        termination_status = [1 + (p in skipped) for p in positions],
    )
    return merge(blank, values)
end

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

function _fixture_datasets(
    with_bounds::Bool,
    with_subsets::Bool,
    with_phase_shifter_angle::Bool,
    with_unit_commitment::Bool,
)
    datasets = [
        _fixture_dataset("ActivePowerVariable", PSY.ThermalStandard),
        _fixture_dataset("ProductionCostExpression", PSY.ThermalStandard),
        _fixture_dataset("VoltageMagnitude", PSY.ACBus),
        _fixture_dataset("NodalBalanceConstraint", PSY.ACBus),
        _fixture_dataset("ActivePowerTimeSeriesParameter", PSY.PowerLoad),
    ]
    if with_phase_shifter_angle
        push!(datasets, _fixture_dataset("PhaseShifterAngle", PSY.ACBus))
    end
    if with_unit_commitment
        push!(
            datasets,
            _fixture_dataset("TimeDurationOn", PSY.ThermalStandard),
            _fixture_dataset("StartUpCostExpression", PSY.ThermalStandard),
            _fixture_dataset("ShutDownCostExpression", PSY.ThermalStandard),
        )
    end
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
        with_network_resolution = true, unwritten_executions = Int[],
        skipped_executions = Int[], settings = Dict(),
        with_phase_shifter_angle = false, attachments = [], with_bounds = false,
        with_subsets = false, with_unit_commitment = false,
        realized = model_type == "decision" && executions > 1 && horizon > 1) -> dir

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

and the table `optimizer_stats` with the columns `FIXTURE_STATS_COLUMNS`, one row per
position.
The settings hold `base_power = FIXTURE_BASE_POWER` and `network_resolution = "nodal"`.
Component labels are sorted names.
`with_bounds = true` adds the `FlowRateConstraint` duals `FlowRateConstraint__Line__lb`
(qualifiers `bound = lower`) and `FlowRateConstraint__Line__ub` (`bound = upper`) on `Line`,
both SU `CostPerEnergy`.
`with_subsets = true` adds `PowerAboveMinimumVariable__ThermalStandard__north` and
`PowerAboveMinimumVariable__ThermalStandard__south` (SU `ActivePower`, no qualifiers) on the
`ThermalStandard` subset axes `north` and `south` that `_fixture_subset_labels` gives; the
last `ThermalStandard` label is in neither.
`with_unit_commitment = true` adds these datasets on `ThermalStandard`:

| Entry type | Units | Container |
|---|---|---|
| `TimeDurationOn` | NU, `Dimensionless` | `aux_variables` |
| `StartUpCostExpression` | NU, `Money` | `expressions` |
| `ShutDownCostExpression` | NU, `Money` | `expressions` |

`model_type = "decision"`: axes `[execution, component, horizon]`, or `[execution,
component]` when `horizon == 1`. Execution `e` starts at `2024-01-01 + (e - 1) *
interval_steps` hours. `model_type = "emulation"`: axes `[time, component]`, `horizon`
time steps of one hour, and `executions` is ignored.
A position is an execution of a decision model or a time step of an emulation model.

Cell values: `10000e + 100c + h + offset`. `e` is the execution (1-based), `c` the position
of the label, `h` the horizon or time step (1-based). The offset is 0.0 for
`ActivePowerVariable`, 0.25 for `ProductionCostExpression`, 0.5 for `VoltageMagnitude`,
0.75 for `ActivePowerTimeSeriesParameter`, 0.875 for `NodalBalanceConstraint`, 0.0625
for `FlowRateConstraint`, 0.125 for `PowerAboveMinimumVariable`, and 0.0 for
`PhaseShifterAngle`, 0.375 for `TimeDurationOn`, 0.3125 for `StartUpCostExpression`, and
0.4375 for `ShutDownCostExpression`.
The `lb` dual holds the negated values of the `ub` dual, and the `south` dataset the negated
values of the `north` one; `c` counts within the subset.
The system must hold at least one `PowerLoad`.
For emulation `e` is 1. Table values at position `p`: `execution = p`,
`objective_value = 1000.0 * p`, `solve_time = 10.0 * p`, `solve_bytes_alloc = 1.0e6 * p`,
`termination_status = 2` for a skipped position and `1` otherwise, and `true` or zero, by
dtype, in every other column.

`settings` is merged into the settings of each model after `base_power` and
`network_resolution`.
`with_phase_shifter_angle = true` adds a `PhaseShifterAngle` dataset (NU, `Angle`, container
`variables`) on the `ACBus` axis. `attachments` is declared in each model; the writer writes
each one as an empty group.

`with_base_power = false` leaves `base_power` out of the settings.
`with_network_resolution = false` leaves `network_resolution` out.

Each model is written position by position, in ascending order. The positions in
`skipped_executions` are marked `SKIPPED` in every dataset, and nothing is written at the
positions in `unwritten_executions`, which stay `UNWRITTEN`. A skipped position keeps its row
of `optimizer_stats`; the row of an unwritten one stays `UNWRITTEN`. Throw `ArgumentError`, before any write, when
a position is outside the model's positions, when the two lists overlap, or when unwritten
positions are given with `status = :success`.

`realized` is the model's `supports_realized_values_post_calculation`. Its default is IOM's
count rule, a decision model with more than one execution, and `false` for the
`horizon == 1` layout, which has no horizon axis.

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
    unwritten_executions::Vector{Int} = Int[],
    skipped_executions::Vector{Int} = Int[],
    settings::Dict{String, Any} = Dict{String, Any}(),
    with_phase_shifter_angle::Bool = false,
    attachments::Vector{IS.OutputAttachment} = IS.OutputAttachment[],
    with_bounds::Bool = false,
    with_subsets::Bool = false,
    with_unit_commitment::Bool = false,
    realized::Bool = model_type == "decision" && executions > 1 && horizon > 1,
)
    hour = Dates.Hour(1)
    tail = IS.OutputAxis[]
    if model_type == "decision"
        lead = IS.ExecutionAxis(FIXTURE_START, interval_steps * hour, executions)
        if horizon > 1
            push!(tail, IS.HorizonAxis(hour, horizon))
        end
    else
        lead = IS.TimeAxis(FIXTURE_START, hour, horizon)
    end
    _check_fixture_positions(
        IS.axis_length(lead), unwritten_executions, skipped_executions, status,
    )
    model_settings = Dict{String, Any}()
    if with_base_power
        model_settings["base_power"] = FIXTURE_BASE_POWER
    end
    if with_network_resolution
        model_settings["network_resolution"] = "nodal"
    end
    merge!(model_settings, settings)
    datasets = _fixture_datasets(
        with_bounds, with_subsets, with_phase_shifter_angle, with_unit_commitment,
    )
    fixture_models = [
        _fixture_model(
            name, sys, lead, tail, datasets;
            realized = realized, settings = model_settings, attachments = attachments,
        ) for name in models
    ]
    producer = IS.ProducerInfo("PowerOperationsModels", "0.1.0", "julia $VERSION")
    doc = IS.OutputsDocument(
        "single", producer, _fixture_bundles([sys]), [m.model for m in fixture_models],
    )
    w = _open_fixture_writer(dir, doc, [sys], fixture_models)
    for m in fixture_models
        _write_fixture_model!(w, m, unwritten_executions, skipped_executions)
    end
    write_status!(w, Val(status))
    return dir
end

"""
    write_synthetic_simulation(dir, uc_sys, ed_sys = uc_sys; steps = 2, status = :success,
        skipped = Dict(), unwritten = Dict()) -> dir

Write the outputs artifact of a simulation of `steps` steps of four hours into `dir`, and
one bundle per distinct System UUID beside it. The execution order is `UC`, `ED`, `EM`:

| Model | Type | System | Positions | Horizon | Realized flag |
|---|---|---|---|---|---|
| `UC` | decision | `uc_sys` | `steps` executions, every 4 hours | 6 hours | `steps > 1` |
| `ED` | decision | `ed_sys` | `4 * steps` executions, every hour | 2 hours | `true` |
| `EM` | emulation | `ed_sys` | `4 * steps` hours | none | `false` |

Every model holds the datasets, cell values and `optimizer_stats` rows that
[`write_synthetic_outputs`](@ref) writes with `with_unit_commitment = true`.
`skipped[model]` and `unwritten[model]` are the positions of that model that
`write_synthetic_outputs` takes as `skipped_executions` and `unwritten_executions`, and
`status` is the same as there.
"""
function write_synthetic_simulation(
    dir::AbstractString,
    uc_sys::PSY.System,
    ed_sys::PSY.System = uc_sys;
    steps::Int = 2,
    status::Symbol = :success,
    skipped::Dict{String, Vector{Int}} = Dict{String, Vector{Int}}(),
    unwritten::Dict{String, Vector{Int}} = Dict{String, Vector{Int}}(),
)
    hour = Dates.Hour(1)
    step = Dates.Hour(4)
    datasets = _fixture_datasets(false, false, false, true)
    settings = Dict{String, Any}(
        "base_power" => FIXTURE_BASE_POWER,
        "network_resolution" => "nodal",
    )
    fixture_models = [
        _fixture_model(
            "UC", uc_sys, IS.ExecutionAxis(FIXTURE_START, step, steps),
            IS.OutputAxis[IS.HorizonAxis(hour, 6)], datasets;
            realized = steps > 1, settings = settings,
        ),
        _fixture_model(
            "ED", ed_sys, IS.ExecutionAxis(FIXTURE_START, hour, 4 * steps),
            IS.OutputAxis[IS.HorizonAxis(hour, 2)], datasets;
            realized = true, settings = settings,
        ),
        _fixture_model(
            "EM", ed_sys, IS.TimeAxis(FIXTURE_START, hour, 4 * steps),
            IS.OutputAxis[], datasets;
            realized = false, settings = settings,
        ),
    ]
    positions = map(fixture_models) do m
        name = IS.get_name(m.model)
        return (get(unwritten, name, Int[]), get(skipped, name, Int[]))
    end
    for (m, (absent, skips)) in zip(fixture_models, positions)
        _check_fixture_positions(IS.axis_length(m.lead), absent, skips, status)
    end
    systems = unique(PSY.get_system_uuid, [uc_sys, ed_sys])
    producer = IS.ProducerInfo("PowerSimulations", "0.0.0", "julia $VERSION")
    doc = IS.OutputsDocument(
        "simulation", producer, _fixture_bundles(systems),
        [m.model for m in fixture_models],
        IS.Simulation.SimulationParams(FIXTURE_START, step, steps, ["UC", "ED", "EM"]),
    )
    w = _open_fixture_writer(dir, doc, systems, fixture_models)
    for (m, (absent, skips)) in zip(fixture_models, positions)
        _write_fixture_model!(w, m, absent, skips)
    end
    write_status!(w, Val(status))
    return dir
end

_fixture_model_type(::IS.ExecutionAxis) = "decision"
_fixture_model_type(::IS.TimeAxis) = "emulation"

# One model of a fixture document with what its writer needs. `lead` is the axis of the
# positions, `tail` holds the horizon axis when the model has one, and `datasets` come from
# `_fixture_datasets`.
function _fixture_model(
    name::String,
    sys::PSY.System,
    lead::IS.OutputAxis,
    tail::Vector{IS.OutputAxis},
    datasets::Vector;
    realized::Bool,
    settings::Dict{String, Any},
    attachments::Vector{IS.OutputAttachment} = IS.OutputAttachment[],
)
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
    model = IS.OutputsModel(;
        name = name, model_type = _fixture_model_type(lead),
        source_data_uuid = string(PSY.get_system_uuid(sys)),
        supports_realized_values_post_calculation = realized,
        settings = settings,
        attachments = attachments,
        axes = IS.OutputAxis[lead, (component_axes[k] for k in axis_keys)..., tail...],
        datasets = IS.OutputDataset[
            _fixture_descriptor(
                d, IS.OutputAxis[lead, component_axes[d.axis_key], tail...],
            ) for d in datasets
        ],
        tables = [_fixture_stats_table(IS.axis_length(lead))],
    )
    axis_data = Dict{Tuple{String, String}, IS.AxisData}(
        (name, IS.axis_name(component_axes[(C, subset)])) =>
            _fixture_axis_data(sys, C, labels[(C, subset)]) for (C, subset) in axis_keys
    )
    return (
        model = model, axis_data = axis_data, lead = lead, tail = tail,
        datasets = datasets, labels = labels,
    )
end

_fixture_bundle_name(sys::PSY.System) = "system-$(PSY.get_system_uuid(sys))"

_fixture_bundles(systems::Vector{PSY.System}) = Dict{String, String}(
    string(PSY.get_system_uuid(sys)) => _fixture_bundle_name(sys) for sys in systems
)

function _open_fixture_writer(
    dir::AbstractString,
    doc::IS.OutputsDocument,
    systems::Vector{PSY.System},
    fixture_models::Vector,
)
    axis_data = merge((m.axis_data for m in fixture_models)...)
    w = IS.open_outputs_writer(dir, doc; axis_data = axis_data)
    for sys in systems
        IS.write_system_bundle(sys, joinpath(dir, _fixture_bundle_name(sys)))
    end
    return w
end

# Write the values `value(e, c, h)` of the `n` rows of dataset `dataset_name` at position `p`.
function _write_fixture_position!(
    w::IS.OutputsWriter, ::IS.ExecutionAxis, tail::Vector{IS.OutputAxis},
    model_name::String, dataset_name::String, value::Function, n::Int, p::Int,
)
    if isempty(tail)
        vals = [value(p, c, 1) for c in 1:n]
    else
        vals = [value(p, c, h) for h in 1:IS.axis_length(only(tail)), c in 1:n]
    end
    IS.write_execution!(w, model_name, dataset_name, vals, p)
    return
end

function _write_fixture_position!(
    w::IS.OutputsWriter, ::IS.TimeAxis, ::Vector{IS.OutputAxis},
    model_name::String, dataset_name::String, value::Function, n::Int, p::Int,
)
    vals = [value(1, c, t) for c in 1:n, t in p:p]
    IS.write_rows!(w, model_name, dataset_name, vals, p:p)
    return
end

# Write the model `m` of `_fixture_model` position by position, in ascending order.
function _write_fixture_model!(
    w::IS.OutputsWriter,
    m::NamedTuple,
    unwritten::Vector{Int},
    skipped::Vector{Int},
)
    name = IS.get_name(m.model)
    for p in setdiff(1:IS.axis_length(m.lead), unwritten)
        IS.write_table_rows!(
            w, name, "optimizer_stats", _fixture_stats_rows(p:p, skipped), p:p,
        )
        if p in skipped
            IS.mark_skipped!(w, name, p:p)
            continue
        end
        for d in m.datasets
            value = (e, c, h) -> d.sign * _fixture_value(d.entry_type, e, c, h)
            _write_fixture_position!(
                w, m.lead, m.tail, name, d.name, value, length(m.labels[d.axis_key]), p,
            )
        end
    end
    for attachment in IS.get_attachments(m.model)
        IS.write_attachment!(Returns(nothing), w, name, IS.get_name(attachment))
    end
    return
end

function _check_fixture_positions(
    n_positions::Int,
    unwritten::Vector{Int},
    skipped::Vector{Int},
    status::Symbol,
)
    outside = filter(p -> !(p in 1:n_positions), [unwritten; skipped])
    if !isempty(outside)
        throw(ArgumentError("positions $outside are outside 1:$n_positions"))
    end
    overlap = intersect(unwritten, skipped)
    if !isempty(overlap)
        throw(ArgumentError("positions $overlap are both unwritten and skipped"))
    end
    if !isempty(unwritten) && status == :success
        throw(
            ArgumentError(
                "status = :success needs every position written or skipped, and positions " *
                "$unwritten are unwritten",
            ),
        )
    end
    return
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
    close(w)
    return
end

# A copy of `sys` with the entities that the multi-axis fixtures name: the reserve `Reg_Up`,
# the areas `area1` and `area2`, the three-winding transformer `T1`, and a forced outage on
# each of the first two lines by name.
function multi_axis_system(sys::PSY.System)
    sys = deepcopy(sys)
    PSY.add_component!(
        sys,
        PSY.OnlineReserve{PSY.ReserveUp}(;
            name = "Reg_Up",
            available = true,
            time_frame = 10.0,
        ),
    )
    for name in ("area1", "area2")
        PSY.add_component!(sys, PSY.Area(name))
    end
    buses = sort!(collect(PSY.get_components(PSY.ACBus, sys)); by = PSY.get_name)
    star = PSY.ACBus(nothing)
    PSY.set_name!(star, "star")
    PSY.set_number!(star, 99)
    PSY.set_bustype!(star, PSY.ACBusTypes.PQ)
    PSY.add_component!(sys, star)
    circuits = map(buses[1:3]) do bus
        arc = PSY.Arc(; from = bus, to = star)
        PSY.add_component!(sys, arc)
        return PSY.TransformerCircuit(true, arc, 1.0)
    end
    PSY.add_component!(
        sys, PSY.ThreeWindingTransformer("T1", circuits[1], circuits[2], circuits[3], star),
    )
    lines = sort!(collect(PSY.get_components(PSY.Line, sys)); by = PSY.get_name)
    for line in lines[1:2]
        PSY.add_supplemental_attribute!(
            sys, line,
            PSY.GeometricDistributionForcedOutage(;
                mean_time_to_recovery = 1.0, outage_transition_probability = 0.1,
            ),
        )
    end
    return sys
end

"""
Return the component axis whose column `j` holds the entities `columns[j]`, and its axis
data. Every column has the same number of entities; row `i` is `(columns[1][i], ...)`.
"""
function multi_axis_component_axis(columns::Vector{<:AbstractVector})
    n = length(first(columns))
    axis = IS.ComponentAxis(
        [IS.ComponentAxisColumn(string(nameof(typeof(first(col))))) for col in columns],
        n,
    )
    ids = Int64[IS.get_id(columns[j][i]) for j in eachindex(columns), i in 1:n]
    labels = String[IS.output_label(columns[j][i]) for j in eachindex(columns), i in 1:n]
    return axis, IS.AxisData(ids, labels)
end

# Cell value of the multi-axis fixture: `rows[k]` is the 1-based row on the `k`-th non-time axis
# in document order, `e` the execution, `h` the horizon or time step.
function multi_axis_value(e::Int, rows::Tuple, h::Int)
    return 10000.0 * e + sum(rows[k] * 10.0^(4 - k) for k in eachindex(rows)) + h
end

"""
    write_multi_axis_outputs(dir, sys, axes, axis_data; executions = 2, horizon = 3,
        interval_steps = 2, model_type = "decision") -> dir

Write an outputs artifact with one model `model` and one dataset
`MultiAxisVariable__test` (entry type `MultiAxisVariable`, SU `ActivePower`, container
`variables`). `axes` are the non-time axes of the dataset in document order and `axis_data`
holds the data of each, by axis name. A decision model has the axes `[execution, axes...,
horizon]`, an emulation model `[time, axes...]` with `horizon` time steps.
`supports_realized_values_post_calculation` is `true` for a decision model with more than
one execution. The cell at
execution `e`, rows `(r1, ...)` of `axes`, and step `h` is `multi_axis_value(e, (r1, ...), h)`.
"""
function write_multi_axis_outputs(
    dir::AbstractString,
    sys::PSY.System,
    axes::Vector{<:IS.OutputAxis},
    axis_data::Dict{String, <:IS.AbstractAxisData};
    executions::Int = 2,
    horizon::Int = 3,
    interval_steps::Int = 2,
    model_type::String = "decision",
)
    hour = Dates.Hour(1)
    uuid = string(PSY.get_system_uuid(sys))
    bundle = "system-$uuid"
    is_decision = model_type == "decision"
    n_exec = is_decision ? executions : 1
    lead = IS.OutputAxis[IS.TimeAxis(FIXTURE_START, hour, horizon)]
    tail = IS.OutputAxis[]
    if is_decision
        lead = IS.OutputAxis[IS.ExecutionAxis(
            FIXTURE_START,
            interval_steps * hour,
            executions,
        )]
        tail = IS.OutputAxis[IS.HorizonAxis(hour, horizon)]
    end
    all_axes = IS.OutputAxis[lead..., axes..., tail...]
    dataset = IS.dataset_descriptor(
        "MultiAxisVariable__test", "MultiAxisVariable", all_axes;
        quantity_kind = "ActivePower", unit_system = IS.SU,
        annotations = Dict("container" => "variables"),
    )
    model = IS.OutputsModel(;
        name = "model", model_type = model_type, source_data_uuid = uuid,
        supports_realized_values_post_calculation = is_decision && executions > 1,
        settings = Dict{String, Any}(
            "base_power" => FIXTURE_BASE_POWER,
            "network_resolution" => "nodal",
        ),
        axes = all_axes, datasets = [dataset],
        tables = [_fixture_stats_table(n_exec)],
    )
    producer = IS.ProducerInfo("PowerOperationsModels", "0.1.0", "julia $VERSION")
    doc = IS.OutputsDocument("single", producer, Dict(uuid => bundle), [model])
    keyed = Dict{Tuple{String, String}, IS.AbstractAxisData}(
        ("model", name) => data for (name, data) in axis_data
    )
    w = IS.open_outputs_writer(dir, doc; axis_data = keyed)
    IS.write_system_bundle(sys, joinpath(dir, bundle))
    # The array has the dimensions of the document axes in reverse; `Tuple(idx)` reversed
    # is the document-order index.
    dims = reverse([IS.axis_length(axis) for axis in all_axes])
    vals = map(CartesianIndices(Tuple(dims))) do idx
        doc_index = reverse(Tuple(idx))
        if is_decision
            return multi_axis_value(
                doc_index[1], doc_index[2:(end - 1)], doc_index[end],
            )
        end
        return multi_axis_value(1, doc_index[2:end], doc_index[1])
    end
    IS.write_values!(w, "model", "MultiAxisVariable__test", vals)
    IS.write_table!(w, "model", "optimizer_stats", _fixture_stats_rows(1:n_exec, Int[]))
    IS.finalize!(w; status = IS.Simulation.RunStatus.SUCCESSFULLY_FINALIZED)
    return dir
end
