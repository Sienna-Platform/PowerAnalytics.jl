const SYSTEM_BASE_POWER_KINDS = Set([
    "ActivePower",
    "ReactivePower",
    "ApparentPower",
    "ElectricalEnergy",
    "ActivePowerChangeRate",
])

# Kinds whose natural unit has the system base in the denominator: a constraint dual in
# USD per per-unit power per step becomes USD per MW per step when divided by the base power.
const SYSTEM_BASE_PRICE_KINDS = Set(["CostPerEnergy"])

"""
Return `values` of `dataset` in natural units. `SU` power quantities are multiplied
by `base_power` when their kind is in `SYSTEM_BASE_POWER_KINDS`. `SU` prices, such as the
dual of a power constraint, are divided by `base_power` when their kind is in
`SYSTEM_BASE_PRICE_KINDS`. A dual of a power constraint stays per model step: it is USD/MWh
only when the step is one hour. `NU` values do not change. The function does not change
`values`.
`model` names the model in error messages. Throw `ArgumentError` for `CU` and for `SU` kinds
not in either table.
"""
function to_natural_units(
    values::AbstractArray,
    dataset::IS.OutputDataset,
    base_power::Float64,
    model::AbstractString,
)
    return _to_natural(values, dataset, base_power, model)
end

# Convert `values` (an array or a vector of columns) to new arrays.
function _to_natural(values, dataset::IS.OutputDataset, base_power::Float64, model)
    return _to_natural(IS.get_unit_system(dataset), values, dataset, base_power, model)
end

function _to_natural(::IS.NaturalUnit, values, ::IS.OutputDataset, ::Float64, model)
    return values
end

function _to_natural(
    ::IS.SystemBaseUnit,
    values,
    dataset::IS.OutputDataset,
    base_power::Float64,
    model,
)
    kind = IS.get_quantity_kind(dataset)
    if kind in SYSTEM_BASE_POWER_KINDS
        return _scale(values, base_power)
    elseif kind in SYSTEM_BASE_PRICE_KINDS
        return _divide(values, base_power)
    end
    return _throw_no_conversion(dataset, kind, model)
end

# ponytail: CU and non-power SU kinds throw; add per-component bases when a metric reads voltages
function _to_natural(
    ::IS.ComponentBaseUnit,
    values,
    dataset::IS.OutputDataset,
    ::Float64,
    model,
)
    return _throw_no_conversion(dataset, IS.get_quantity_kind(dataset), model)
end

function _scale(values::AbstractArray{<:Number}, factor::Float64)
    return values .* factor
end

function _scale(columns::AbstractVector{<:AbstractVector}, factor::Float64)
    return map(column -> _scale(column, factor), columns)
end

function _divide(values::AbstractArray{<:Number}, divisor::Float64)
    return values ./ divisor
end

function _divide(columns::AbstractVector{<:AbstractVector}, divisor::Float64)
    return map(column -> _divide(column, divisor), columns)
end

function _throw_no_conversion(dataset::IS.OutputDataset, kind, model)
    throw(
        ArgumentError(
            "model $model: " *
            "cannot convert dataset $(IS.get_name(dataset)) of kind $kind in unit " *
            "system $(IS.get_unit_system(dataset)) to natural units",
        ),
    )
end
