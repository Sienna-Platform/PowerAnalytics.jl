const SYSTEM_BASE_POWER_KINDS = Set([
    "ActivePower",
    "ReactivePower",
    "ApparentPower",
    "ElectricalEnergy",
    "ActivePowerChangeRate",
])

"""
Return a copy of `values` of `dataset` in natural units. `SU` power quantities are multiplied
by `base_power` when their kind is in `SYSTEM_BASE_POWER_KINDS`. `NU` values do not change. `model` names the model in error messages. Throw `ArgumentError`
for `CU` and for `SU` kinds not in the table.
"""
function to_natural_units(
    values::AbstractArray,
    dataset::IS.OutputDataset,
    base_power::Float64,
    model::AbstractString,
)
    return _to_natural!(copy(values), dataset, base_power, model)
end

# Convert `values` (an array or a vector of columns) in place.
function _to_natural!(values, dataset::IS.OutputDataset, base_power::Float64, model)
    return _to_natural!(IS.get_unit_system(dataset), values, dataset, base_power, model)
end

function _to_natural!(::IS.NaturalUnit, values, ::IS.OutputDataset, ::Float64, model)
    return values
end

function _to_natural!(
    ::IS.SystemBaseUnit,
    values,
    dataset::IS.OutputDataset,
    base_power::Float64,
    model,
)
    kind = IS.get_quantity_kind(dataset)
    if !(kind in SYSTEM_BASE_POWER_KINDS)
        _throw_no_conversion(dataset, kind, model)
    end
    _scale!(values, base_power)
    return values
end

# ponytail: CU and non-power SU kinds throw; add per-component bases when a metric reads voltages
function _to_natural!(
    ::IS.ComponentBaseUnit,
    values,
    dataset::IS.OutputDataset,
    ::Float64,
    model,
)
    return _throw_no_conversion(dataset, IS.get_quantity_kind(dataset), model)
end

function _scale!(values::AbstractArray{<:Number}, factor::Float64)
    values .*= factor
    return
end

function _scale!(columns::AbstractVector{<:AbstractVector}, factor::Float64)
    foreach(column -> _scale!(column, factor), columns)
    return
end

function _throw_no_conversion(dataset::IS.OutputDataset, kind, model)
    throw(
        ArgumentError(
            "model $model: " *
            "cannot convert dataset $(IS.dataset_name(dataset)) of kind $kind in unit " *
            "system $(IS.get_unit_system(dataset)) to natural units",
        ),
    )
end
