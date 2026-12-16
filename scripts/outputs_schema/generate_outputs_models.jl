import JSON
import OpenAPI

const REPO = dirname(dirname(@__DIR__))
const SCHEMAS = joinpath(REPO, "schemas", "outputs")

# The OpenAPI.jl schema engine tries every `oneOf` branch, discards the branch errors, and
# reports only `oneOf` when no branch matches. In the schema copies a generated package
# embeds, each `oneOf` with a discriminator mapping becomes a check of the discriminator
# value plus one `if`/`then` per mapping entry, so an error points into the selected branch.
# Every branch must require the discriminator property and fix it to its mapping key; then
# the rewrite accepts exactly the values the `oneOf` accepts.
const _RESOURCE_LINE =
    r"id = \"([^\"]+)\", retrieval = \"[^\"]+\", media_type = \"[^\"]+\", json = _schema_resource\(\"([^\"]+)\"\)"
const _DISPATCH_CONFLICTS = ("type", "required", "properties", "allOf", "if", "then", "else")

_json_object(pairs...) = JSON.Object{String, Any}(pairs...)

function _resolve(resources, file::AbstractString, ref::AbstractString)
    base, pointer = match(r"\A([^#]*)#?(.*)\z", ref).captures
    if isempty(base)
        target = file
    elseif haskey(resources.ids, base)
        target = resources.ids[base]
    else
        error("$file: \$ref $ref names no embedded schema resource")
    end
    node = resources.documents[target]
    for token in split(pointer, '/'; keepempty = false)
        key = replace(token, "~1" => "/", "~0" => "~")
        haskey(node, key) || error("$file: \$ref $ref does not resolve at $key")
        node = node[key]
    end
    return node
end

function _check_branch(resources, where_::AbstractString, file, property, key, ref)
    branch = _resolve(resources, file, ref)
    context = "$where_: discriminator mapping \"$key\" => $ref"
    get(branch, "type", nothing) == "object" || error("$context is not an object schema")
    property in get(branch, "required", ()) ||
        error("$context does not require \"$property\"")
    pinned = get(get(get(branch, "properties", Dict()), property, Dict()), "const", nothing)
    pinned == key || error("$context does not fix \"$property\" to \"$key\"")
    return
end

function _dispatch_by_discriminator(resources, file, location, node)
    where_ = "$file#$location"
    property = node["discriminator"]["propertyName"]
    haskey(node["discriminator"], "mapping") ||
        error("$where_: discriminated oneOf has no mapping")
    mapping = node["discriminator"]["mapping"]
    for keyword in _DISPATCH_CONFLICTS
        haskey(node, keyword) && error("$where_: discriminated oneOf has a \"$keyword\"")
    end
    branches = node["oneOf"]
    (
        all(branch -> collect(keys(branch)) == ["\$ref"], branches) &&
        sort([branch["\$ref"] for branch in branches]) == sort(collect(values(mapping)))
    ) || error("$where_: the oneOf branches are not the discriminator mapping targets")
    for (key, ref) in mapping
        _check_branch(resources, where_, file, property, key, ref)
    end
    output = _json_object()
    for (keyword, value) in node
        if keyword == "oneOf"
            output["type"] = "object"
            output["required"] = Any[property]
            output["properties"] =
                _json_object(property => _json_object("enum" => collect(Any, keys(mapping))))
            output["allOf"] = Any[
                _json_object(
                    "if" => _json_object(
                        "type" => "object",
                        "required" => Any[property],
                        "properties" => _json_object(property => _json_object("const" => key)),
                    ),
                    "then" => _json_object("\$ref" => ref),
                ) for (key, ref) in mapping
            ]
        else
            output[keyword] = value
        end
    end
    return output
end

function _rewrite_discriminated(resources, file, location, node::AbstractDict)
    output = _json_object()
    for (key, value) in node
        output[key] = _rewrite_discriminated(resources, file, "$location/$key", value)
    end
    if haskey(output, "oneOf") && haskey(output, "discriminator")
        return _dispatch_by_discriminator(resources, file, location, output)
    end
    return output
end

_rewrite_discriminated(resources, file, location, node::AbstractVector) = Any[
    _rewrite_discriminated(resources, file, "$location/$(i - 1)", item) for
    (i, item) in enumerate(node)
]

_rewrite_discriminated(resources, file, location, node) = node

function dispatch_discriminated_one_of(module_path::AbstractString)
    schema_dir = joinpath(dirname(module_path), "schemas")
    ids = Dict(m[1] => m[2] for m in eachmatch(_RESOURCE_LINE, read(module_path, String)))
    isempty(ids) && error("$module_path lists no embedded schema resources")
    documents = Dict(
        file => JSON.parse(read(joinpath(schema_dir, file), String)) for file in values(ids)
    )
    resources = (ids = ids, documents = documents)
    for file in sort!(collect(values(ids)))
        text = JSON.json(_rewrite_discriminated(resources, file, "", documents[file]))
        text == JSON.json(documents[file]) || write(joinpath(schema_dir, file), text)
    end
    return nothing
end

# Generates <name>.jl/src from an index below schemas/outputs/ with
# OpenAPI.jl, then inserts the public `decode` and `encode` wrappers before the module end.
const CODEC_DEFINITIONS = """
\"\"\"
    decode(T, value[, validate])

Build a `T` from parsed JSON data (a scalar, `Vector`, or `AbstractDict`). `validate`
defaults to true, which checks the value against the schema the generated package embeds.
\"\"\"
decode(::Type{T}, value) where {T} = _decode(T, value)
decode(::Type{T}, value, validate::Bool) where {T} = _decode(T, value, validate)

\"\"\"
    encode(value)

Reduce a generated model to JSON-ready data.
\"\"\"
encode(value) = _encode(value)

export decode, encode, SchemaValidationError, DecodeError

"""

const CONVENTION_DEFINITIONS = """
\"\"\"
    check_power_convention(document::AbstractDict)

Check the vocabulary fields of a parsed outputs document against the power convention.
Throw `SchemaValidationError` when `kind`, a `model_type`, a `quantity_kind`, a
`network_resolution`, an attachment `format`, a qualifier key or value, or an annotation key or
value is not in the power vocabulary, when a model has no `base_power` or `network_resolution`
setting, or when a dataset of a decision or emulation model has no `container` annotation.
Return `nothing` otherwise.
\"\"\"
function check_power_convention(document::AbstractDict)
    decode(PowerConvention, document)
    return nothing
end

export check_power_convention, QuantityKind, ContainerKind

"""

function generate(index::AbstractString, name::AbstractString, definitions::AbstractString)
    module_path = joinpath(REPO, "$name.jl", "src", "$name.jl")
    mkpath(dirname(module_path))
    OpenAPI.client(
        joinpath(SCHEMAS, index);
        name = name,
        path = module_path,
        datetime = :zoned,
        models_only = true,
    )
    dispatch_discriminated_one_of(module_path)
    src = read(module_path, String)
    module_end = first(findlast("end # module", src))
    write(module_path, src[1:(module_end - 1)] * definitions * src[module_end:end])
    return nothing
end

generate(
    joinpath("infrastructure", "openapi-outputs.json"),
    "InfrastructureOutputSchemas",
    CODEC_DEFINITIONS,
)
generate(
    joinpath("power", "openapi-outputs-power.json"),
    "PowerOutputSchemas",
    CODEC_DEFINITIONS * CONVENTION_DEFINITIONS,
)
