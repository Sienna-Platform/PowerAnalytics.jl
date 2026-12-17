# Ratings that bind rows of every layout read_lmp prices. With the first set, a Line row, a
# series-chain row and a post-contingency Line row bind. With the second, the chain row and
# the post-contingency row of the parallel group under the geometric outage bind.
const _MG_LMP_CASES = (
    "component rows" => [
        (PSY.Line, "1-6-i_1", PSY.set_rating!, 0.6),
        (PSY.Line, "3-11-i_1", PSY.set_rating!, 1.2),
    ],
    "aggregate rows" => [
        (PSY.Line, "3-11-i_1", PSY.set_rating!, 1.2),
        (PSY.Line, "1-4-i_1", PSY.set_rating_b!, 0.8),
        (PSY.Line, "1-4-i_2", PSY.set_rating_b!, 0.8),
    ],
)

function _mg_lmp_system(ratings)
    sys = merge_gate_system()
    for (T, name, setter, value) in ratings
        setter(PSY.get_component(T, sys, name), value * PSY.u"SU")
    end
    return sys
end

@testset "LMPs of the merge-gate model" begin
    for (case, ratings) in _MG_LMP_CASES
        @testset "$case" begin
            model, dir = merge_gate_model(; system = _mg_lmp_system(ratings))
            reference = lmp_reference(model)
            @test nonzero_dual_count(model, POM.FlowRateConstraint) >= 1
            @test nonzero_dual_count(model, POM.PostContingencyFlowRateConstraint) >= 1
            total = reference.energy .+ reference.congestion .+ reference.contingency
            @test any(
                t -> maximum(total[t, :]) - minimum(total[t, :]) > 1.0,
                axes(total, 1),
            )

            out = load_outputs(dir)
            parts = (
                energy = read_lmp(out; component = :energy),
                congestion = read_lmp(out; component = :congestion),
                contingency = read_lmp(out; component = :contingency),
                total = read_lmp(out),
            )
            expected = (
                energy = reference.energy,
                congestion = reference.congestion,
                contingency = reference.contingency,
                total = total,
            )
            for part in keys(parts)
                frame = parts[part]
                @test names(frame) == [DATETIME_COL; reference.buses]
                @test DataFrames.nrow(frame) == size(expected[part], 1)
                for (j, bus) in enumerate(reference.buses)
                    @test frame[!, bus] ≈ expected[part][:, j] atol = 1e-6
                end
            end
        end
    end
end
