using Test, JSON, PowerOutputSchemas

const FIXTURES = joinpath(dirname(dirname(@__DIR__)), "test", "fixtures", "outputs")
const KINDS = ("single", "simulation", "power_flow", "security_analysis")

load_fixture(kind) = JSON.parsefile(joinpath(FIXTURES, "valid", kind, "outputs.json"))
first_model(doc) = first(doc["models"])

function unit_column!(doc)
    column = first_model(doc)["tables"][1]["columns"][1]
    column["quantity_kind"] = "GasFlowRate"
    column["unit_system"] = "NATURAL_UNITS"
    column["units"] = "m3/s"
    return
end

function add_attachment!(doc, format)
    first_model(doc)["attachments"] = [
        JSON.Object("name" => "network_factors", "format" => format, "format_version" => 1),
    ]
    return
end

const REJECTED = [
    ("dataset quantity_kind outside the registry",
        doc -> first_model(doc)["datasets"][1]["quantity_kind"] = "GasFlowRate"),
    ("column quantity_kind outside the registry", unit_column!),
    ("model_type outside the power list",
        doc -> first_model(doc)["model_type"] = "gas_flow"),
    ("kind outside the power list", doc -> doc["kind"] = "gas_flow"),
    ("settings without base_power",
        doc -> delete!(first_model(doc)["settings"], "base_power")),
    ("settings with base_power zero",
        doc -> first_model(doc)["settings"]["base_power"] = 0),
    ("settings without network_resolution",
        doc -> delete!(first_model(doc)["settings"], "network_resolution")),
    ("network_resolution outside the list",
        doc -> first_model(doc)["settings"]["network_resolution"] = "aggregate"),
    ("network_resolution that is a boolean",
        doc -> first_model(doc)["settings"]["network_resolution"] = true),
    ("attachment format outside the power list",
        doc -> add_attachment!(doc, "gas_network_data")),
]

@testset "the valid fixtures follow the power convention" begin
    for kind in KINDS
        @test isnothing(PowerOutputSchemas.check_power_convention(load_fixture(kind)))
    end
end

@testset "$name" for (name, mutate!) in REJECTED
    doc = load_fixture("single")
    mutate!(doc)
    check = PowerOutputSchemas.check_power_convention
    @test_throws PowerOutputSchemas.SchemaValidationError check(doc)
end

@testset "quantity_kind outside the registry in the last dataset of the last model" begin
    doc = load_fixture("simulation")
    doc["models"][end]["datasets"][end]["quantity_kind"] = "GasFlowRate"
    @test_throws PowerOutputSchemas.SchemaValidationError PowerOutputSchemas.check_power_convention(
        doc,
    )
end

@testset "a power_network_factors attachment follows the power convention" begin
    doc = load_fixture("single")
    add_attachment!(doc, "power_network_factors")
    @test isnothing(PowerOutputSchemas.check_power_convention(doc))
end

@testset "network_resolution $value follows the power convention" for value in
                                                                        ("area", "system")
    doc = load_fixture("single")
    first_model(doc)["settings"]["network_resolution"] = value
    @test isnothing(PowerOutputSchemas.check_power_convention(doc))
end

@testset "network_resolution is required in the last model" begin
    doc = load_fixture("simulation")
    delete!(doc["models"][end]["settings"], "network_resolution")
    @test_throws PowerOutputSchemas.SchemaValidationError PowerOutputSchemas.check_power_convention(
        doc,
    )
end

@testset "quantities registry ships with the package" begin
    registry = PowerOutputSchemas.quantities()
    entry = registry["entries"]["PowerFlowActivePowerInjection"]
    @test entry["component_type"] == "ACBus"
    @test entry["unit_system"] == "SYSTEM_BASE"
    source = joinpath(dirname(dirname(@__DIR__)), "schemas", "outputs", "power", "quantities.json")
    @test registry == JSON.parsefile(source; dicttype = Dict{String, Any})
end
