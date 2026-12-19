# For now, for the built-in metrics, we are mostly just testing that they can all be called
# without error, though I've built out the structure to do much more than that. TODO it
# would be great if we did.

(results_uc, results_ed) = run_test_sim(TEST_RESULT_DIR, TEST_SIM_NAME)
results_compact = run_test_prob_compact()
const ResultType = AbstractDataFrame

@testset "Test make_component_metric_from_entry" begin
    entry = PSI.ActivePowerVariable
    my_calc_active_power = PA.make_component_metric_from_entry("MyActivePower", entry)
    @test get_name(my_calc_active_power) == "MyActivePower"
    comp = get_component(ThermalStandard, get_system(results_uc), "Solitude")
    my_result = my_calc_active_power(make_selector(comp), results_uc)
    existing_result = PA.read_component_result(results_uc, entry, comp)
    @test get_time_vec(my_result) == get_time_vec(existing_result)
    @test get_data_vec(my_result) == get_data_vec(existing_result)
end

@testset "Test make_system_metric_from_entry" begin
    entry = PSI.SystemBalanceSlackUp
    my_calc_system_slack_up = PA.make_system_metric_from_entry("MySystemSlackUp", entry)
    @test get_name(my_calc_system_slack_up) == "MySystemSlackUp"
    my_result = my_calc_system_slack_up(results_ed)
    existing_result = PA.read_system_result(results_ed, entry)
    @test get_time_vec(my_result) == get_time_vec(existing_result)
    @test get_data_vec(my_result) == get_data_vec(existing_result)
end

# TEST EACH BUILT-IN METRIC INDIVIDUALLY
# Future implementers of built-in metrics must add tests as shown below or this will trigger
function test_metric(::Val{metric_name}) where {metric_name}
    throw("Could not find test for $metric_name")
end

function test_metric(::Val{:calc_active_power})
    @test calc_active_power(make_selector(ThermalStandard), results_uc) isa ResultType
end

function test_metric(::Val{:calc_active_power_forecast})
    @test calc_active_power_forecast(make_selector(RenewableDispatch), results_uc) isa
          ResultType
end

function test_metric(::Val{:calc_active_power_in})
    @test calc_active_power_in(make_selector(EnergyReservoirStorage), results_uc) isa
          ResultType
end

function test_metric(::Val{:calc_active_power_out})
    @test calc_active_power_out(make_selector(EnergyReservoirStorage), results_uc) isa
          ResultType
end

function test_metric(::Val{:calc_capacity_factor})
    @test calc_capacity_factor(make_selector(RenewableDispatch), results_uc) isa ResultType
end

function test_metric(::Val{:calc_reserve_requirement})
    @test calc_reserve_requirement(
        make_selector(VariableReserve{ReserveUp}),
        results_uc,
    ) isa
          ResultType
end

function test_metric(::Val{:calc_curtailment})
    # TODO broken for groupby = :each?
    @test calc_curtailment(make_selector(RenewableDispatch; groupby = :all), results_uc) isa
          ResultType
end

function test_metric(::Val{:calc_curtailment_frac})
    @test calc_curtailment_frac(make_selector(RenewableDispatch), results_uc) isa ResultType
end

function test_metric(::Val{:calc_discharge_cycles})
    @test calc_discharge_cycles(make_selector(EnergyReservoirStorage), results_uc) isa
          ResultType
end

function test_metric(::Val{:calc_integration})
    # TODO broken for groupby = :each?
    @test calc_integration(make_selector(RenewableDispatch; groupby = :all), results_uc) isa
          ResultType
end

function test_metric(::Val{:calc_is_slack_up})
    @test calc_is_slack_up(results_ed) isa ResultType
end

function test_metric(::Val{:calc_load_forecast})
    @test calc_load_forecast(make_selector(ElectricLoad), results_uc) isa ResultType
end

function test_metric(::Val{:calc_load_from_storage})
    @test calc_load_from_storage(make_selector(EnergyReservoirStorage), results_uc) isa
          ResultType
end

function test_metric(::Val{:calc_net_load_forecast})
    @test calc_load_from_storage(make_selector(EnergyReservoirStorage), results_uc) isa
          ResultType
end

function test_metric(::Val{:calc_production_cost})
    @test calc_production_cost(make_selector(ThermalStandard), results_uc) isa ResultType
end

function test_metric(::Val{:calc_shutdown_cost})
    @test calc_shutdown_cost(make_selector(ThermalStandard), results_uc) isa ResultType
end

function test_metric(::Val{:calc_startup_cost})
    @test calc_startup_cost(make_selector(ThermalStandard), results_uc) isa ResultType
end

function test_metric(::Val{:calc_stored_energy})
    @test calc_stored_energy(make_selector(EnergyReservoirStorage), results_uc) isa
          ResultType
end

function test_metric(::Val{:calc_sum_bytes_alloc})
    @test calc_sum_bytes_alloc(results_uc) isa ResultType
end

function test_metric(::Val{:calc_sum_objective_value})
    @test calc_sum_objective_value(results_uc) isa ResultType
end

function test_metric(::Val{:calc_sum_solve_time})
    @test calc_sum_solve_time(results_uc) isa ResultType
end

function test_metric(::Val{:calc_system_load_forecast})
    @test calc_system_load_forecast(results_uc) isa ResultType
end

function test_metric(::Val{:calc_system_load_from_storage})
    @test calc_system_load_from_storage(results_uc) isa ResultType
end

function test_metric(::Val{:calc_system_slack_up})
    @test calc_system_slack_up(results_ed) isa ResultType
end

function test_metric(::Val{:calc_system_slack_down})
    computed = calc_system_slack_down(results_ed)
    @test computed isa ResultType
    # Same entry as reading the stored system variable directly
    @test get_data_vec(computed) ==
          get_data_vec(PA.read_system_result(results_ed, PSI.SystemBalanceSlackDown))
end

# The test simulation has no `Source` components with input/output time series, so these
# check that the metrics read their own entry, which the thermal units do not have
function test_metric(::Val{:calc_active_power_in_forecast})
    thermal = first(get_components(ThermalStandard, get_system(results_uc)))
    @test_throws "ActivePowerInTimeSeriesParameter__ThermalStandard" calc_active_power_in_forecast(
        make_selector(thermal),
        results_uc,
    )
end

function test_metric(::Val{:calc_active_power_out_forecast})
    thermal = first(get_components(ThermalStandard, get_system(results_uc)))
    @test_throws "ActivePowerOutTimeSeriesParameter__ThermalStandard" calc_active_power_out_forecast(
        make_selector(thermal),
        results_uc,
    )
end

function test_metric(::Val{:calc_power_output})
    selector = make_selector(ThermalStandard; groupby = :all)
    computed = calc_power_output(selector, results_compact)
    @test computed isa ResultType
    # `PowerOutput` is the total output, so it is never below the output above minimum
    # that a compact formulation optimizes over, and above it whenever a unit is on
    above_min =
        PA.make_component_metric_from_entry("AboveMin", PSI.PowerAboveMinimumVariable)
    above_min_vals = get_data_vec(above_min(selector, results_compact))
    @test all(get_data_vec(computed) .>= above_min_vals .- 1e-6)
    @test sum(get_data_vec(computed)) > sum(above_min_vals)
end

function test_metric(::Val{:calc_total_cost})
    @test calc_total_cost(make_selector(ThermalStandard), results_uc) isa ResultType
end

all_metric_names = filter(x -> getproperty(PowerAnalytics.Metrics, x) isa Metric,
    names(PowerAnalytics.Metrics))

@testset for metric_name in all_metric_names
    @test isconst(PowerAnalytics.Metrics, metric_name)
    test_metric(Val(metric_name))
end

@testset "Test read_component_result without the component's column" begin
    # `OptimizationProblemResults` cannot select columns, so the missing column is caught
    # after reading the stored key
    comp = ThermalStandard(nothing)
    @test PSI.VariableKey(PSI.PowerAboveMinimumVariable, ThermalStandard) in
          PSI.list_variable_keys(results_compact)
    @test_throws NoResultError PA.read_component_result(
        results_compact, PSI.PowerAboveMinimumVariable, comp)
end

@testset "Test make_calc_reserve_provision" begin
    sys = get_system(results_uc)
    reg = get_component(VariableReserve{ReserveUp}, sys, "REG1")
    calc_reg = make_calc_reserve_provision(reg)
    @test get_name(calc_reg) == "ReserveProvision(VariableReserve{ReserveUp}__REG1)"
    # Up and down products may share a name; their metrics must not
    @test get_name(make_calc_reserve_provision(VariableReserve{ReserveUp}(nothing))) !=
          get_name(make_calc_reserve_provision(VariableReserve{ReserveDown}(nothing)))

    # Reads the per-service key, whose columns are the contributing devices
    key =
        PSI.VariableKey(PSI.ActivePowerReserveVariable, VariableReserve{ReserveUp}, "REG1")
    raw = only(
        values(
            PSI.read_results_with_keys(results_uc, [key];
                table_format = IS.TableFormat.WIDE),
        ),
    )
    contributing = get_contributing_devices(sys, reg)
    @test Set(get_data_cols(raw)) == Set(get_name.(contributing))
    for comp in contributing
        @test get_data_vec(calc_reg(make_selector(comp), results_uc)) ==
              raw[!, get_name(comp)]
    end
    thermal = make_selector(in(Set(contributing)), ThermalStandard; groupby = :all)
    thermal_names = get_name.(get_components(in(Set(contributing)), ThermalStandard, sys))
    @test get_data_vec(calc_reg(thermal, results_uc)) ≈
          vec(sum(Matrix(raw[!, thermal_names]); dims = 2))

    # Respects the time window like the other metrics
    t0 = raw[3, DATETIME_COL]
    windowed = calc_reg(thermal, results_uc; initial_time = t0, horizon = 4)
    @test get_time_vec(windowed) == raw[3:6, DATETIME_COL]

    # A device that does not contribute, and results without the reserve, have no result
    non_contributing = first(
        c for c in get_components(ThermalStandard, sys) if !(c in Set(contributing))
    )
    @test_throws NoResultError calc_reg(make_selector(non_contributing), results_uc)
    @test_throws NoResultError calc_reg(make_selector(first(contributing)), results_ed)
end

@testset "Test calc_reserve_requirement" begin
    sys = get_system(results_uc)
    reg = get_component(VariableReserve{ReserveUp}, sys, "REG1")

    # Reads the per-service parameter, whose single column is the service
    key = PSI.ParameterKey(
        PSI.RequirementTimeSeriesParameter, VariableReserve{ReserveUp}, "REG1")
    raw = only(
        values(
            PSI.read_results_with_keys(results_uc, [key];
                table_format = IS.TableFormat.WIDE),
        ),
    )
    single = calc_reserve_requirement(make_selector(reg), results_uc)
    @test get_time_vec(single) == raw[!, DATETIME_COL]
    @test get_data_vec(single) == raw[!, "REG1"]

    # Same units as the provision: the test case has no reserve slack, so the contributing
    # devices meet the requirement exactly
    calc_reg = make_calc_reserve_provision(reg)
    provision = sum(
        get_data_vec(calc_reg(make_selector(comp), results_uc)) for
        comp in get_contributing_devices(sys, reg)
    )
    @test provision ≈ get_data_vec(single)

    # A `groupby = :all` type selector matches the single-service result (REG1 is the
    # only upward reserve in the test system)
    all_up = make_selector(VariableReserve{ReserveUp}; groupby = :all)
    @test get_data_vec(calc_reserve_requirement(all_up, results_uc)) ≈ get_data_vec(single)

    # Respects the time window like the other metrics
    t0 = raw[3, DATETIME_COL]
    windowed =
        calc_reserve_requirement(make_selector(reg), results_uc; initial_time = t0,
            horizon = 4)
    @test get_time_vec(windowed) == raw[3:6, DATETIME_COL]

    # A non-service component, and results without the reserve, have no requirement
    thermal = first(get_components(ThermalStandard, sys))
    @test_throws NoResultError calc_reserve_requirement(make_selector(thermal), results_uc)
    @test_throws NoResultError calc_reserve_requirement(make_selector(reg), results_ed)
end

# Regression test for https://github.com/Sienna-Platform/PowerAnalytics.jl/issues/54.
# Computing a `ComponentTimedMetric` over a type-based `ComponentSelector` (the original
# reproducer was `calc_active_power(make_selector(ThermalStandard), results_uc)`) was
# reported to hit `StackOverflowError`. The bug is not reproducible on current `main`
# (the `IS.ComponentSelector` contract guarantees `get_components` returns components, not
# selectors, so `_compute_one` cannot recurse via dispatch). This test pins the reproducer
# down explicitly so any future regression of either the IS contract or PowerAnalytics'
# dispatch chain is caught immediately.
@testset "Regression: Issue #54 — calc_active_power with ComponentSelector dispatch" begin
    result = calc_active_power(make_selector(ThermalStandard), results_uc)
    @test result isa ResultType
    @test DATETIME_COL in names(result)
    @test length(get_data_cols(result)) >= 1
end
