import JSON
import InfrastructureOutputSchemas
import PowerOutputSchemas

const SCHEMAS_DIR = joinpath(dirname(@__DIR__), "schemas", "outputs", "power")
# A copy of SiennaSchemas Core/units.json (commit 9ffffa4). Update it when that file changes.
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

const FIXTURES = joinpath(@__DIR__, "fixtures", "outputs")

@testset "fixture corpus is complete" begin
    valid = readdir(joinpath(FIXTURES, "valid"))
    @test Set(valid) == Set(["single", "simulation", "power_flow", "security_analysis"])
    for d in valid
        @test JSON.parsefile(joinpath(FIXTURES, "valid", d, "outputs.json"))["kind"] == d
    end
end

@testset "the fixtures follow the power convention" begin
    raw = JSON.parsefile(joinpath(FIXTURES, "valid", "simulation", "outputs.json"))
    doc = InfrastructureOutputSchemas.decode(
        InfrastructureOutputSchemas.OutputsDocument,
        raw,
    )
    @test isnothing(PowerOutputSchemas.check_power_convention(raw))
    @test [m.name for m in doc.models] == ["UC", "ED", "EM"]
end

@testset "every qualifier key of the power convention has a description" begin
    convention = SCHEMA_DOCS["PowerConvention.json"]
    dataset = convention["properties"]["models"]["items"]["properties"]["datasets"]["items"]
    qualifiers = dataset["properties"]["qualifiers"]["properties"]
    @test !isempty(qualifiers)
    for (key, schema) in qualifiers
        @test !isempty(get(schema, "description", ""))
    end
end
