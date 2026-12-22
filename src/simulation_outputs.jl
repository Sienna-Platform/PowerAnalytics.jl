"""
The outputs of every model of one simulation run, each a [`LoadedOutputs`](@ref). Models on
the same system share it. Use [`load_simulation_outputs`](@ref) to create one.
"""
struct SimulationOutputs
    directory::String
    execution_order::Vector{String}
    models::Dict{String, LoadedOutputs}
end

_get_directory(s::SimulationOutputs) = s.directory
_get_execution_order(s::SimulationOutputs) = s.execution_order
_get_models(s::SimulationOutputs) = s.models

_execution_order(doc::IS.OutputsDocument)::Vector{String} =
    IS.get_simulation(doc).execution_order

"""
Open the simulation outputs in `directory` and load every model of the run. Each system is
loaded once, without its time series, and the models on it share it. Select a model with
[`get_model_outputs`](@ref).

Throw `ArgumentError` when the outputs are not of a simulation, or when their status is not
`SUCCESSFULLY_FINALIZED` (for example `RUNNING` or `FAILED`) and `ignore_status` is `false`.
With `ignore_status = true` such outputs open with a warning, and unwritten parts read as
missing.
"""
function load_simulation_outputs(
    directory::AbstractString;
    ignore_status::Bool = false,
)::SimulationOutputs
    reader = _open_reader(directory, ignore_status)
    doc = IS.get_document(reader)
    if !IS.has_simulation(doc)
        throw(
            ArgumentError(
                "outputs in $directory are of kind $(IS.get_kind(doc)) and have no " *
                "simulation. Load them with load_outputs.",
            ),
        )
    end
    systems = Dict{String, PSY.System}(
        uuid => _load_bundle(directory, doc, uuid) for uuid in keys(IS.get_systems(doc))
    )
    execution_order = _execution_order(doc)
    models = Dict{String, LoadedOutputs}()
    for name in execution_order
        uuid = IS.get_source_data_uuid(IS.get_model(reader, name))
        models[name] = _attach(reader, name, systems[uuid], ignore_status)
    end
    return SimulationOutputs(directory, execution_order, models)
end

"Return the names of the models of the run, in the order in which each step runs them."
list_model_names(s::SimulationOutputs)::Vector{String} = copy(_get_execution_order(s))

"""
Return the outputs of the model `name`. Throw `ArgumentError` when the run has no model of
that name.
"""
function get_model_outputs(s::SimulationOutputs, name::AbstractString)::LoadedOutputs
    models = _get_models(s)
    if !haskey(models, name)
        throw(
            ArgumentError(
                "simulation outputs in $(_get_directory(s)) have no model $name. The " *
                "models are $(join(_get_execution_order(s), ", "))",
            ),
        )
    end
    return models[name]
end
