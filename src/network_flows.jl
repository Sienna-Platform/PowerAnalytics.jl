const NETWORK_FACTORS_ATTACHMENT = "network_factors"
const NETWORK_FACTORS_FORMAT = "power_network_factors"
const NETWORK_FACTORS_FORMAT_VERSION = 1

function _network_resolution(o::LoadedOutputs)
    settings = IS.get_settings(get_model(o))
    name = get_model_name(o)
    if !haskey(settings, "network_resolution")
        throw(ArgumentError("model $name has no network_resolution in its settings"))
    end
    _check_network_resolution(settings["network_resolution"], name)
    return
end

function _check_network_resolution(value::AbstractString, name::String)
    if value == "aggregate"
        throw(
            ArgumentError(
                "model $name has network_resolution \"aggregate\": it has no branch flows, " *
                "so it has no network factors",
            ),
        )
    elseif value != "nodal"
        throw(
            ArgumentError(
                "model $name has network_resolution \"$value\", expected \"nodal\" " *
                "or \"aggregate\"",
            ),
        )
    end
    return
end

function _check_network_resolution(value, name::String)
    throw(
        ArgumentError(
            "model $name has network_resolution $(repr(value)), expected a string",
        ),
    )
end

function _has_dataset(model::IS.OutputsModel, entry_type::String)
    for d in IS.get_datasets(model)
        if IS.get_entry_type(d) == entry_type
            return true
        end
    end
    return false
end

function _check_attachment_format(a::IS.OutputsAttachment, model_name::String)
    if IS.get_format(a) != NETWORK_FACTORS_FORMAT
        throw(
            ArgumentError(
                "model $model_name: attachment $(IS.get_name(a)) has format " *
                "\"$(IS.get_format(a))\", expected \"$NETWORK_FACTORS_FORMAT\"",
            ),
        )
    end
    if IS.get_format_version(a) != NETWORK_FACTORS_FORMAT_VERSION
        throw(
            ArgumentError(
                "model $model_name: attachment $(IS.get_name(a)) has format version " *
                "$(IS.get_format_version(a)), expected $NETWORK_FACTORS_FORMAT_VERSION",
            ),
        )
    end
    return
end

function _check_system_uuid(::Nothing, expected::Base.UUID, model_name::String)
    throw(
        ArgumentError(
            "model $model_name: the factor data holds no system UUID, expected $expected",
        ),
    )
end

function _check_system_uuid(factor_uuid::Base.UUID, expected::Base.UUID, model_name::String)
    if factor_uuid != expected
        throw(
            ArgumentError(
                "model $model_name: the factor data was built for system $factor_uuid, " *
                "but the system is $expected",
            ),
        )
    end
    return
end

function _bus_number(sys::PSY.System, label::AbstractString, dataset::String)
    bus = PSY.get_component(PSY.ACBus, sys, label)
    if isnothing(bus)
        throw(
            ArgumentError(
                "dataset $dataset has bus label \"$label\", which names no ACBus of the system",
            ),
        )
    end
    return PSY.get_number(bus)
end

"""
Read the branch factors that the model of `o` carries in its `network_factors` attachment.

Throw `ArgumentError` when:
- the model settings have no `network_resolution`, or it is `"aggregate"`;
- the model holds a `PhaseShifterAngle` dataset (variable phase shifters are not supported);
- the model is nodal but declares no `network_factors` attachment;
- the attachment format or version is not `"power_network_factors"` version 1, or the factor
  data was built for a system other than the source system of the model or the system of `o`.

Branch flows use the static rating `PSY.get_rating(br, PSY.NU)`. Time-varying ratings and
`rating_b`/`rating_c` are not supported.
"""
function load_network_factors(o::LoadedOutputs)
    model = get_model(o)
    name = get_model_name(o)
    _network_resolution(o)
    if _has_dataset(model, "PhaseShifterAngle")
        throw(
            ArgumentError(
                "model $name holds a PhaseShifterAngle dataset: variable phase shifters " *
                "are not supported for network factors",
            ),
        )
    end
    if !IS.has_attachment(model, NETWORK_FACTORS_ATTACHMENT)
        throw(
            ArgumentError(
                "model $name is nodal but declares no $NETWORK_FACTORS_ATTACHMENT " *
                "attachment. Producers write it only for static-topology PTDF models. " *
                "A DCP model writes its own branch flow datasets; read them with " *
                "read_component_output.",
            ),
        )
    end
    _check_attachment_format(IS.get_attachment(model, NETWORK_FACTORS_ATTACHMENT), name)
    factors = IS.open_attachment(
        PMC.read_branch_factors,
        get_reader(o),
        name,
        NETWORK_FACTORS_ATTACHMENT,
    )
    factor_uuid = PMC.get_system_uuid(PMC.get_core(factors))
    _check_system_uuid(factor_uuid, Base.UUID(IS.get_source_data_uuid(model)), name)
    _check_system_uuid(factor_uuid, PSY.get_system_uuid(IS.get_source_data(o)), name)
    return factors::PMC.BranchFactors
end
