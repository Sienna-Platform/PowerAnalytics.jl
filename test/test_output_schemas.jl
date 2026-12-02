import JSON
import InfrastructureOutputSchemas

const SCHEMAS_DIR = joinpath(dirname(@__DIR__), "schemas", "outputs", "power")
# A copy of SiennaSchemas Core/units.json (commit 7233f9b). Update it when that file changes.
const UNITS_JSON = joinpath(@__DIR__, "fixtures", "sienna_schemas", "units.json")

const SCHEMA_DOCS = Dict{String, Any}(
    f => JSON.parsefile(joinpath(SCHEMAS_DIR, f)) for
    f in readdir(SCHEMAS_DIR) if endswith(f, ".json")
)

@testset "QuantityKind enum is in sync with units.json" begin
    units = JSON.parsefile(UNITS_JSON)
    names = [q["name"] for q in units["quantity_kinds"]]
    common = SCHEMA_DOCS["common.json"]
    @test common["\$defs"]["QuantityKind"]["enum"] == names
end

@testset "quantities.json rows are well formed" begin
    reg = SCHEMA_DOCS["quantities.json"]
    for (name, row) in reg["entries"]
        @test row["unit_system"] in ("SYSTEM_BASE", "COMPONENT_BASE", "NATURAL_UNITS")
        @test !haskey(row, "base_reference")
        @test (row["units"] == "pu") == (row["unit_system"] != "NATURAL_UNITS")
    end
end

const FIXTURES = joinpath(@__DIR__, "fixtures", "outputs")

@testset "fixture corpus is complete" begin
    valid = readdir(joinpath(FIXTURES, "valid"))
    @test Set(valid) == Set(["single", "simulation", "power_flow", "security_analysis"])
    for d in valid
        @test JSON.parsefile(joinpath(FIXTURES, "valid", d, "outputs.json"))["kind"] == d
    end
end

@testset "PowerAnalytics loads PowerOutputSchemas and the fixtures follow the power convention" begin
    raw = JSON.parsefile(joinpath(FIXTURES, "valid", "simulation", "outputs.json"))
    doc = InfrastructureOutputSchemas.decode(
        InfrastructureOutputSchemas.OutputsDocument,
        raw,
    )
    @test isnothing(PowerAnalytics.PowerOutputSchemas.check_power_convention(raw))
    @test [m.name for m in doc.models] == ["UC", "ED", "EM"]
end
