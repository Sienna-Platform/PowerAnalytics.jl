# The merge-gate model: `_case11_with_forecast()` under PTDF with radial and degree-two
# reductions, an up reserve served by the thermal units, and two outages of different concrete
# types under `SecurityConstrainedStaticBranch`, with the duals that price energy and
# congestion. Its outputs file holds every layout of the generic outputs schema.

const MERGE_GATE_RESERVE = "Reg_Up"
const MERGE_GATE_GEOMETRIC_LINE = "4-5-i_1"
# The fixed outage trips a Line and a TwoWindingTransformer, so the security-constrained
# models of both types hold its rows.
const MERGE_GATE_FIXED_LINE = "1-6-i_1"
const MERGE_GATE_FIXED_TRANSFORMER = "9-5-i_1"
# Both outages monitor a parallel group, two Lines, and a TwoWindingTransformer.
const MERGE_GATE_MONITORED = (
    (PSY.Line, "1-4-i_1"),
    (PSY.Line, "1-4-i_2"),
    (PSY.Line, "4-5-i_1"),
    (PSY.Line, "1-9-i_1"),
    (PSY.TwoWindingTransformer, "9-5-i_1"),
)

# The fraction of each load's peak at the five steps of every forecast window.
const _MERGE_GATE_LOAD_PROFILE = [0.5, 0.6, 0.7, 0.7, 0.7]
# Marginal costs in $/MWh. The cheapest unit is at bus 5; the fixed outage trips 9-5-i_1, which
# leaves 4-5-i_1 its only path, so that line's post-contingency limit binds and prices
# congestion.
const MERGE_GATE_COSTS = (
    "generator-5-1" => 10.0,
    "generator-4-1" => 20.0,
    "generator-3-1" => 30.0,
    "generator-1-2" => 40.0,
    "generator-1-1" => 50.0,
)
const _MERGE_GATE_REQUIREMENT_MW = 60.0
const _MERGE_GATE_REQUIREMENT_PROFILE = [0.7, 0.8, 1.0, 1.0, 1.0]

const MERGE_GATE_OPTIMIZER = JuMP.optimizer_with_attributes(
    HiGHS.Optimizer,
    "time_limit" => 100.0,
    "random_seed" => 12345,
    "log_to_console" => false,
)

_merge_gate_windows(sys::PSY.System) = collect(PSY.get_forecast_initial_times(sys))
_merge_gate_resolution(sys::PSY.System) = only(PSY.get_time_series_resolutions(sys))

# The fixture's forecast is load41's peak times 5 to 9, above the units' capacity, and the
# other loads have none. Every load gets a forecast that the units serve with the reserve
# after either outage.
function _set_merge_gate_loads!(sys::PSY.System)
    windows = _merge_gate_windows(sys)
    resolution = _merge_gate_resolution(sys)
    PSY.remove_time_series!(sys, PSY.Deterministic)
    for load in PSY.get_components(PSY.StandardLoad, sys)
        peak = PSY.get_max_active_power(load, PSY.u"MW")
        forecast = PSY.Deterministic(
            "max_active_power",
            Dict(w => _MERGE_GATE_LOAD_PROFILE .* peak for w in windows),
            resolution;
            PSB.natural_units("active_power", "MW")...,
        )
        PSY.add_time_series!(sys, load, forecast)
    end
    return
end

function _set_merge_gate_costs!(sys::PSY.System)
    for (name, slope) in MERGE_GATE_COSTS
        unit = PSY.get_component(PSY.ThermalStandard, sys, name)
        cost = PSY.get_operation_cost(unit)
        PSY.set_operation_cost!(
            unit,
            PSY.ThermalGenerationCost(;
                variable_operation_cost = PSY.CostCurve(PSY.LinearCurve(slope)),
                fixed = PSY.get_fixed(cost),
                start_up = PSY.get_start_up(cost),
                shut_down = PSY.get_shut_down(cost),
            ),
        )
    end
    return
end

function _add_merge_gate_reserve!(sys::PSY.System)
    reserve = PSY.OnlineReserve{PSY.ReserveUp}(;
        name = MERGE_GATE_RESERVE,
        available = true,
        time_frame = 10.0,
        requirement = _MERGE_GATE_REQUIREMENT_MW,
        sustained_time = 3600.0,
        max_output_fraction = 1.0,
        max_participation_factor = 1.0,
        deployed_fraction = 0.0,
    )
    PSY.add_service!(sys, reserve, collect(PSY.get_components(PSY.ThermalStandard, sys)))
    requirement = PSY.Deterministic(
        "requirement",
        Dict(
            w => _MERGE_GATE_REQUIREMENT_MW .* _MERGE_GATE_REQUIREMENT_PROFILE for
            w in _merge_gate_windows(sys)
        ),
        _merge_gate_resolution(sys);
        PSB.natural_units("active_power", "MW")...,
    )
    PSY.add_time_series!(sys, reserve, requirement)
    return
end

function _add_merge_gate_outages!(sys::PSY.System)
    monitored = PSY.ACTransmission[
        PSY.get_component(T, sys, name) for (T, name) in MERGE_GATE_MONITORED
    ]
    geometric = PSY.GeometricDistributionForcedOutage(;
        mean_time_to_recovery = 10,
        outage_transition_probability = 0.9999,
        monitored_components = monitored,
    )
    PSY.add_supplemental_attribute!(
        sys,
        PSY.get_component(PSY.Line, sys, MERGE_GATE_GEOMETRIC_LINE),
        geometric,
    )
    fixed = PSY.FixedForcedOutage(; outage_status = 1.0, monitored_components = monitored)
    for component in (
        PSY.get_component(PSY.Line, sys, MERGE_GATE_FIXED_LINE),
        PSY.get_component(PSY.TwoWindingTransformer, sys, MERGE_GATE_FIXED_TRANSFORMER),
    )
        PSY.add_supplemental_attribute!(sys, component, fixed)
    end
    return
end

"Return the System of the merge-gate model."
function merge_gate_system()
    sys = _case11_with_forecast()
    _set_merge_gate_loads!(sys)
    _set_merge_gate_costs!(sys)
    _add_merge_gate_reserve!(sys)
    _add_merge_gate_outages!(sys)
    return sys
end

"""
Return the template of the merge-gate model. `reserve` is the service model of the up
reserve, and the branch models request the duals `branch_duals`.
"""
function merge_gate_template(;
    reserve::POM.ServiceModel = POM.ServiceModel(
        PSY.OnlineReserve{PSY.ReserveUp},
        POM.RangeReserve,
    ),
    branch_duals = [POM.FlowRateConstraint, POM.PostContingencyFlowRateConstraint],
)
    network = POM.NetworkModel(
        POM.PTDFNetworkModel;
        network_source = POM.SystemNetworkSource([
            PNM.RadialReduction(),
            PNM.DegreeTwoReduction(),
        ]),
        duals = [POM.CopperPlateBalanceConstraint],
    )
    template = POM.PowerOperationsProblemTemplate(network)
    POM.set_device_model!(template, PSY.ThermalStandard, POM.ThermalBasicDispatch)
    POM.set_device_model!(template, PSY.StandardLoad, POM.StaticPowerLoad)
    for T in (PSY.Line, PSY.TwoWindingTransformer)
        POM.set_device_model!(
            template,
            POM.DeviceModel(
                T,
                POM.SecurityConstrainedStaticBranch;
                duals = branch_duals,
            ),
        )
    end
    POM.set_service_model!(template, reserve)
    return template
end

"""
Build and solve the merge-gate model of `system` and `template` with HiGHS, writing its
outputs under `output_dir`. Call `after_build(model)` between the build and the solve. Return
the model and the directory of its outputs file. Throw if the build or the solve fails.
"""
function merge_gate_model(;
    system::PSY.System = merge_gate_system(),
    template = merge_gate_template(),
    output_dir::AbstractString = mktempdir(; cleanup = true),
    after_build::Function = model -> nothing,
)
    model = POM.DecisionModel(template, system; optimizer = MERGE_GATE_OPTIMIZER)
    log_file = joinpath(output_dir, "operation_problem.log")
    build_status = POM.build!(model; output_dir = output_dir, console_level = Logging.Error)
    if build_status != IOM.ModelBuildStatus.BUILT
        error("The merge-gate model did not build: $build_status. See $log_file.")
    end
    after_build(model)
    run_status = POM.solve!(model)
    if run_status != IOM.RunStatus.SUCCESSFULLY_FINALIZED
        error("The merge-gate model did not solve: $run_status. See $log_file.")
    end
    return model, IOM.get_output_dir(model)
end
