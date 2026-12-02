test_lo_sys = PSB.build_system(PSB.PSITestSystems, "c_sys5")

function _error_message(f)
    try
        f()
    catch e
        return sprint(showerror, e)
    end
    return ""
end

function _count_components(sys::PSY.System)
    return length(collect(PSY.get_components(PSY.Component, sys)))
end

@testset "load_outputs one-argument form loads the bundled system" begin
    dir = write_synthetic_outputs(mktempdir(), test_lo_sys)
    out = load_outputs(dir)
    loaded = IS.get_source_data(out)
    @test PSY.get_name(loaded) == PSY.get_name(test_lo_sys)
    @test _count_components(loaded) == _count_components(test_lo_sys)
    @test PA.get_model_name(out) == "model"
    @test IS.get_name(PA.get_model(out)) == "model"
    @test IS.get_models(IS.get_document(PA.get_reader(out))) == [PA.get_model(out)]
end

@testset "load_outputs one-argument form throws when a bundle component is renamed" begin
    dir = write_synthetic_outputs(mktempdir(), test_lo_sys)
    bundle = joinpath(dir, only(filter(startswith("system-"), readdir(dir))))
    bundled = PSY.from_file(bundle)
    renamed = first(PSY.get_components(PSY.ThermalStandard, bundled))
    PSY.set_name!(bundled, renamed, "renamed_unit")
    PSY.to_file(bundled, bundle; force = true)
    @test_throws ArgumentError load_outputs(dir)
end

@testset "load_outputs two-argument form validates the components" begin
    dir = write_synthetic_outputs(mktempdir(), test_lo_sys)
    out = load_outputs(dir, test_lo_sys)
    @test IS.get_source_data(out) === test_lo_sys
    short_sys = deepcopy(test_lo_sys)
    removed = first(PSY.get_components(PSY.ThermalStandard, short_sys))
    PSY.remove_component!(short_sys, removed)
    @test_throws ArgumentError load_outputs(dir, short_sys)
end

@testset "load_outputs throws for a FAILED artifact" begin
    dir = write_synthetic_outputs(mktempdir(), test_lo_sys; status = :failed)
    @test_throws ArgumentError load_outputs(dir)
    msg = _error_message(() -> load_outputs(dir))
    @test occursin(dir, msg)
    @test occursin("FAILED", msg)
end

@testset "load_outputs loads a RUNNING artifact" begin
    dir = write_synthetic_outputs(mktempdir(), test_lo_sys; status = :running)
    out = load_outputs(dir)
    @test PA.get_model_name(out) == "model"
end

@testset "load_outputs needs the model keyword for two models" begin
    dir = write_synthetic_outputs(mktempdir(), test_lo_sys; models = ["alpha", "beta"])
    @test_throws ArgumentError load_outputs(dir)
    msg = _error_message(() -> load_outputs(dir))
    @test occursin("alpha", msg) && occursin("beta", msg)
    @test PA.get_model_name(load_outputs(dir; model = "beta")) == "beta"
    @test_throws ArgumentError load_outputs(dir; model = "gamma")
    @test occursin(dir, _error_message(() -> load_outputs(dir; model = "gamma")))
end

@testset "get_base_power reads the model settings" begin
    dir = write_synthetic_outputs(mktempdir(), test_lo_sys; model_type = "emulation")
    @test PA.get_base_power(load_outputs(dir)) == FIXTURE_BASE_POWER
end

@testset "get_base_power throws when settings lack base_power" begin
    dir = write_synthetic_outputs(mktempdir(), test_lo_sys; with_base_power = false)
    out = load_outputs(dir, test_lo_sys)
    @test_throws ArgumentError PA.get_base_power(out)
    @test occursin(
        "model model has no base_power",
        _error_message(() -> PA.get_base_power(out)),
    )
end
