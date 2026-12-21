# The RTS dispatch model of the network-flow and LMP tests. Each test sets the network model
# and the Line model; the other device models are fixed.
function _rts_template(
    network::POM.NetworkModel,
    line_model::POM.DeviceModel;
    transformer_model::POM.DeviceModel = POM.DeviceModel(
        PSY.TwoWindingTransformer, POM.StaticBranch),
)
    template = POM.PowerOperationsProblemTemplate(network)
    POM.set_device_model!(template, PSY.ThermalStandard, POM.ThermalDispatchNoMin)
    POM.set_device_model!(template, PSY.RenewableDispatch, POM.RenewableFullDispatch)
    POM.set_device_model!(template, PSY.RenewableNonDispatch, POM.FixedOutput)
    POM.set_device_model!(template, PSY.PowerLoad, POM.StaticPowerLoad)
    POM.set_device_model!(template, line_model)
    POM.set_device_model!(template, PSY.HydroDispatch, POM.HydroDispatchRunOfRiver)
    POM.set_device_model!(template, transformer_model)
    return template
end

# Solve `sys`; return the model and the outputs loaded with the bundled system.
function _solve_rts(
    sys::PSY.System,
    network::POM.NetworkModel,
    line_model::POM.DeviceModel;
    kwargs...,
)
    model = POM.DecisionModel(_rts_template(network, line_model; kwargs...), sys;
        optimizer = HiGHS.Optimizer, horizon = Dates.Hour(24))
    @test POM.build!(model; output_dir = mktempdir()) == IOM.ModelBuildStatus.BUILT
    @test POM.solve!(model) == IOM.RunStatus.SUCCESSFULLY_FINALIZED
    return model, load_outputs(IOM.get_output_dir(model))
end
