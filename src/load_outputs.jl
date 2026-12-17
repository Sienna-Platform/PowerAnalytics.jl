"""
An outputs artifact opened for reading, with the system it describes.
Use `load_outputs` to create one.
"""
struct LoadedOutputs <: IS.Outputs
    reader::IS.OutputsReader
    model::String
    system::PSY.System
    # ponytail: holds one full frame per dataset read until `o` is freed. Add an eviction rule
    # when one session reads more datasets than memory holds.
    wide_frames::Dict{String, DataFrame}
    # The ids of each component axis read to tell apart datasets on subset axes.
    axis_ids::Dict{String, Set{Int64}}
end

function LoadedOutputs(reader::IS.OutputsReader, model::String, system::PSY.System)
    return LoadedOutputs(
        reader, model, system, Dict{String, DataFrame}(), Dict{String, Set{Int64}}(),
    )
end

IS.get_source_data(o::LoadedOutputs) = o.system

"Return the `IS.OutputsReader` of the artifact."
get_reader(o::LoadedOutputs) = o.reader

"Return the name of the selected model."
get_model_name(o::LoadedOutputs) = o.model

"Return the selected `IS.OutputsModel`."
get_model(o::LoadedOutputs) = IS.get_model(get_reader(o), get_model_name(o))

_get_wide_frames(o::LoadedOutputs) = o.wide_frames
_get_axis_ids(o::LoadedOutputs) = o.axis_ids

"""
Return the base power of the selected model, in MVA. Throw `ArgumentError` when the model
settings have no `base_power`.
"""
function get_base_power(o::LoadedOutputs)
    settings = IS.get_settings(get_model(o))
    if !haskey(settings, "base_power")
        throw(
            ArgumentError(
                "model $(get_model_name(o)) has no base_power in its settings",
            ),
        )
    end
    return Float64(settings["base_power"])
end

function _open_reader(directory::AbstractString)
    reader = IS.open_outputs_reader(
        directory;
        check = PowerOutputSchemas.check_power_convention,
    )
    status = IS.get_status(IS.get_document(reader))
    if status == IS.Simulation.RunStatus.FAILED
        throw(ArgumentError("outputs in $directory have status $status"))
    end
    return reader
end

function _select_model(reader::IS.OutputsReader, directory, ::Nothing)
    names = IS.list_models(reader)
    if length(names) != 1
        throw(
            ArgumentError(
                "outputs in $directory hold $(length(names)) models: $(join(names, ", ")). " *
                "Pass the `model` keyword.",
            ),
        )
    end
    return only(names)
end

function _select_model(reader::IS.OutputsReader, directory, name::AbstractString)
    return IS.get_name(IS.get_model(reader, name))
end

function _attach(reader::IS.OutputsReader, name::String, sys::PSY.System)
    IS.validate_components(reader, name, sys.data)
    return LoadedOutputs(reader, name, sys)
end

"""
Open the outputs artifact in `directory`, load the system bundled with it, and check that
every component of the model axes exists in it. Select a model
with `model`. It is optional when the artifact holds one model. Throw `ArgumentError` when
the status of the artifact is `FAILED` or the model is not clear.
"""
function load_outputs(directory::AbstractString; model::Union{Nothing, String} = nothing)
    reader = _open_reader(directory)
    name = _select_model(reader, directory, model)
    doc = IS.get_document(reader)
    uuid = IS.get_source_data_uuid(IS.get_model(reader, name))
    system_dir = joinpath(directory, IS.get_systems(doc)[uuid])
    sys = PSY.from_file(system_dir; time_series_read_only = true)
    loaded = _attach(reader, name, sys)
    # from_file mints a new UUID; the factor data and the document name the source UUID.
    PSY.set_system_uuid!(sys, Base.UUID(uuid))
    return loaded
end

"""
Open the outputs artifact in `directory` and attach `sys`. Check that every component label
of the model axes exists in `sys`. Throw `ArgumentError` when a label is missing or the
status of the artifact is `FAILED`.
"""
function load_outputs(
    directory::AbstractString,
    sys::PSY.System;
    model::Union{Nothing, String} = nothing,
)
    reader = _open_reader(directory)
    name = _select_model(reader, directory, model)
    return _attach(reader, name, sys)
end
