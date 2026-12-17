import JuMP

include(joinpath(TEST_DIR, "pom_merge_gate.jl"))

# The PTDF network of the merge-gate system reduces these two Lines to one parallel group.
const _MG_PARALLEL_LINES = ("1-4-i_1", "1-4-i_2")

mg_model, mg_dir = POMMergeGate.merge_gate_model()
mg_out = load_outputs(mg_dir)

@testset "parallel group flow" begin
    sys = IOM.get_system(mg_model)
    lines = [PSY.get_component(PSY.Line, sys, name) for name in _MG_PARALLEL_LINES]
    ids = sort!([IS.get_id(line) for line in lines])
    entry = PA.ExpressionName("PTDFBranchFlow")
    rows =
        PA._read_aggregate_rows(mg_out, entry, PA.BRANCH_AGGREGATES_AXIS, nothing, nothing)
    label = only(l for (l, members) in rows.members if !isdisjoint(members, ids))
    @test sort(rows.members[label]) == ids
    model = PA.get_model(mg_out)
    dataset = PA._find_dataset(mg_out, rows.datasets[label])
    @test IS.get_entry_type(dataset) == "PTDFBranchFlow"
    @test IS.axis_signature(model, dataset) ==
          ["execution", "aggregate:branch_aggregates", "horizon"]

    container = IOM.get_optimization_container(mg_model)
    flow = IOM.get_expression(container, POM.PTDFBranchFlow, PSY.Line)
    base = PA.get_base_power(mg_out)
    solved = [JuMP.value(flow[label, t]) * base for t in IOM.get_time_steps(container)]
    @test isapprox(rows.frame[!, label], solved; atol = 1e-6)

    members = sum(
        get_data_vec(compute(calc_network_branch_flow, mg_out, line)) for line in lines
    )
    @test isapprox(members, rows.frame[!, label]; atol = 1e-4)
end
