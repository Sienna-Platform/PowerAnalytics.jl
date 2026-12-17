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
    ("decision dataset without annotations",
        doc -> delete!(first_model(doc)["datasets"][1], "annotations")),
    ("container outside ContainerKind",
        doc -> first_model(doc)["datasets"][1]["annotations"]["container"] = "store"),
    ("decision dataset with annotations but no container",
        doc -> first_model(doc)["datasets"][1]["annotations"] = JSON.Object("kind" => "x")),
    ("annotation key outside the vocabulary",
        doc -> first_model(doc)["datasets"][1]["annotations"]["owner"] = "x"),
    ("qualifier key outside the vocabulary",
        doc -> first_model(doc)["datasets"][1]["qualifiers"] = JSON.Object("direction" => "up")),
    ("qualifier value outside its list",
        doc -> first_model(doc)["datasets"][1]["qualifiers"] = JSON.Object("bound" => "lb")),
    ("feedforward_target that is not an entry type name",
        doc -> first_model(doc)["datasets"][1]["qualifiers"] =
            JSON.Object("feedforward_target" => "active_power")),
    ("feedforward_source that is empty",
        doc -> first_model(doc)["datasets"][1]["qualifiers"] =
            JSON.Object("feedforward_source" => "")),
    ("feedforward_source with a type parameter",
        doc -> first_model(doc)["datasets"][1]["qualifiers"] =
            JSON.Object("feedforward_source" => "RegularizationVariable{ChargeSide}")),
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

@testset "a power_flow dataset needs no annotations" begin
    doc = load_fixture("power_flow")
    @test !haskey(first_model(doc)["datasets"][1], "annotations")
    @test isnothing(PowerOutputSchemas.check_power_convention(doc))
end

const QUALIFIER_VALUES = (
    "bound" => ("lower", "upper"),
    "flow_direction" => ("from_to", "to_from"),
    "reserve_direction" => ("up", "down"),
    "reserve_scale" => ("unscaled", "deployed"),
    "reserve_side" => ("discharge", "charge"),
    "power" => ("active", "reactive"),
    "ramp_direction" => ("up", "down"),
    "commitment_state" => ("on", "off"),
    "commitment_transition" => ("start", "stop"),
    "start_stage" => ("hot", "warm"),
    "voltage" => ("angle", "magnitude", "real", "imaginary"),
    "current" => ("real", "imaginary", "magnitude"),
    "terminal" => ("from", "to"),
    "power_side" => ("output", "input"),
    "contingency" => ("generator", "branch"),
    "octagon_facet" => ("plus_plus", "plus_minus", "minus_plus", "minus_minus"),
    "sign" => ("positive", "negative"),
    "relation" => (
        "definition",
        "envelope",
        "exclusivity",
        "segment_selection",
        "commitment_gate",
        "interval_balance",
        "operational_limit",
    ),
    "feedforward_source" => ("ActivePowerVariable", "OnVariable"),
    "feedforward_target" => ("ActivePowerVariable", "PowerAboveMinimumVariable"),
)

@testset "qualifier $key = $value follows the power convention" for (key, values) in
                                                                   QUALIFIER_VALUES,
    value in values

    doc = load_fixture("single")
    first_model(doc)["datasets"][1]["qualifiers"] = JSON.Object(key => value)
    @test isnothing(PowerOutputSchemas.check_power_convention(doc))
end

@testset "container $kind follows the power convention" for kind in
                                                            ("variables", "aux_variables",
    "parameters", "expressions", "duals")

    doc = load_fixture("single")
    first_model(doc)["datasets"][1]["annotations"]["container"] = kind
    @test isnothing(PowerOutputSchemas.check_power_convention(doc))
end

@testset "the quantity registry is gone" begin
    @test !isdefined(PowerOutputSchemas, :quantities)
    @test !isdefined(PowerOutputSchemas, :QUANTITIES_PATH)
end
