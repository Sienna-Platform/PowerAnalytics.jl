const SYSTEM_BASE_POWER_EXPONENT = Dict(
    "ActivePower" => 1,
    "ReactivePower" => 1,
    "ApparentPower" => 1,
    "ElectricalEnergy" => 1,
    "ActivePowerChangeRate" => 1,
)

"""
Convert `values` of `dataset` to natural units. `SU` power quantities are multiplied by
`base_power` to the power of their exponent in `SYSTEM_BASE_POWER_EXPONENT`. `NU` values
are returned unchanged. `model` names the model in error messages. Throw `ArgumentError`
for `CU` and for `SU` kinds not in the table.
"""
function to_natural_units(
    values::AbstractArray,
    dataset::IS.OutputDataset,
    base_power::Float64,
    model::AbstractString,
)
    return _to_natural(IS.get_unit_system(dataset), values, dataset, base_power, model)
end

function _to_natural(
    ::IS.NaturalUnit,
    values,
    ::IS.OutputDataset,
    ::Float64,
    ::AbstractString,
)
    return values
end

function _to_natural(
    ::IS.SystemBaseUnit,
    values,
    dataset::IS.OutputDataset,
    base_power,
    model,
)
    kind = IS.get_quantity_kind(dataset)
    if !haskey(SYSTEM_BASE_POWER_EXPONENT, kind)
        _throw_no_conversion(dataset, kind, model)
    end
    return values .* base_power^SYSTEM_BASE_POWER_EXPONENT[kind]
end

# ponytail: CU and non-power SU kinds throw; add per-component bases when a metric reads voltages
function _to_natural(
    ::IS.ComponentBaseUnit,
    values,
    dataset::IS.OutputDataset,
    ::Float64,
    model::AbstractString,
)
    return _throw_no_conversion(dataset, IS.get_quantity_kind(dataset), model)
end

function _model_prefix(model::AbstractString)
    if isempty(model)
        return ""
    end
    return "model $model: "
end

function _throw_no_conversion(dataset::IS.OutputDataset, kind, model)
    throw(
        ArgumentError(
            _model_prefix(model) *
            "cannot convert dataset $(_dataset_label(dataset)) of kind $kind in unit " *
            "system $(IS.get_unit_system(dataset)) to natural units",
        ),
    )
end
