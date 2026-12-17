# Reference locational marginal prices of a solved POM `DecisionModel`, computed from the
# duals of its JuMP constraints and the factors of its network model, without the outputs
# file. With load d_i at bus i in the right-hand side of each row, a minimization gives
#
#     LMP_i = λ_s(i) + Σ_rows μ PTDF[arc, i] + Σ_post-contingency rows μ MODF_c[arc, i],
#
# where λ_s(i) is the balance dual of the subnetwork of bus i, `arc` is the arc whose flow
# the row bounds, and `c` is the outage of a post-contingency row. A dual keeps the sign
# JuMP gives it. The objective is in USD per per-unit power per model step, so each part is
# divided by the base power and the step length in hours to give USD/MWh.

# The cells of a constraint container: the index tuple and the constraint of each.
_constraint_cells(c::JuMP.Containers.DenseAxisArray) = [(k.I, c[k]) for k in keys(c)]
_constraint_cells(c::JuMP.Containers.SparseAxisArray) = collect(pairs(c.data))

# The arc of every row name of the branch catalog, over all branch types.
function _reference_arcs(catalog::PNM.BranchCatalog)
    arcs = Dict{String, Tuple{Int, Int}}()
    for name_to_arc in values(PNM.get_name_to_arc_maps(catalog)), (name, arc) in name_to_arc
        if get(arcs, name, arc) != arc
            error("The branch catalog files the row $name under two arcs.")
        end
        arcs[name] = arc
    end
    return arcs
end

function _reference_keys(container, entry_type::Type)
    return [
        k for
        k in keys(IOM.get_constraints(container)) if IOM.get_entry_type(k) == entry_type
    ]
end

"The number of constraints of `entry_type` in the solved `model` with a nonzero dual."
function nonzero_dual_count(model, entry_type::Type)
    container = IOM.get_optimization_container(model)
    refs = Set{JuMP.ConstraintRef}()
    for key in _reference_keys(container, entry_type)
        for (_, con) in _constraint_cells(IOM.get_constraints(container)[key])
            abs(JuMP.dual(con)) > 1e-7 && push!(refs, con)
        end
    end
    return length(refs)
end

"""
Return the reference prices of `model` as a named tuple: `buses`, the bus names in the order
of the bus axis of the network matrix, and the `energy`, `congestion` and `contingency` parts
in USD/MWh, each a (step × bus) matrix.
"""
function lmp_reference(model)
    container = IOM.get_optimization_container(model)
    sys = IOM.get_system(model)
    network = IOM.get_network_model(IOM.get_template(model))
    matrix = IOM.get_network_matrix(network)
    numbers = collect(PNM.get_bus_axis(matrix))
    position = Dict(n => i for (i, n) in enumerate(numbers))
    steps = IOM.get_time_steps(container)
    scale =
        PSY.get_base_power(sys) *
        Dates.value(Dates.Millisecond(IOM.get_resolution(model))) /
        3_600_000
    arcs = _reference_arcs(POM.get_branch_catalog(network))
    seen = Set{JuMP.ConstraintRef}()

    energy = zeros(length(steps), length(numbers))
    balance = IOM.get_constraint(container, POM.CopperPlateBalanceConstraint, PSY.System)
    for (reference, members) in IOM.get_subnetworks(network), n in members
        haskey(position, n) || continue
        for t in steps
            energy[t, position[n]] = JuMP.dual(balance[reference, t])
        end
    end

    congestion = zeros(length(steps), length(numbers))
    for key in _reference_keys(container, POM.FlowRateConstraint)
        for ((name, t), con) in _constraint_cells(IOM.get_constraints(container)[key])
            con in seen && continue
            push!(seen, con)
            mu = JuMP.dual(con)
            iszero(mu) && continue
            congestion[t, :] .+= mu .* matrix[arcs[name], :]
        end
    end

    contingency = zeros(length(steps), length(numbers))
    keys_pc = _reference_keys(container, POM.PostContingencyFlowRateConstraint)
    if !isempty(keys_pc)
        modf = IOM.get_contingency_matrix(network)
        specs = PNM.get_registered_contingencies(modf)
        modf_position = Dict(n => i for (i, n) in enumerate(PNM.get_bus_axis(modf)))
        columns = [modf_position[n] for n in numbers]
        for key in keys_pc
            for ((outage, name, t), con) in
                _constraint_cells(IOM.get_constraints(container)[key])
                con in seen && continue
                push!(seen, con)
                mu = JuMP.dual(con)
                iszero(mu) && continue
                row = modf[arcs[name], specs[parse(Int, outage)].modification]
                contingency[t, :] .+= mu .* row[columns]
            end
        end
    end

    buses = [PSY.get_name(PSY.get_bus(sys, n)) for n in numbers]
    return (
        buses = buses,
        energy = energy ./ scale,
        congestion = congestion ./ scale,
        contingency = contingency ./ scale,
    )
end
