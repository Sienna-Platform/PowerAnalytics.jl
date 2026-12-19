# `case11_network_reductions` with a load forecast, so a `DecisionModel` builds on it.
function _case11_with_forecast()
    sys = deepcopy(PSB.build_system(PSB.PSITestSystems, "case11_network_reductions"))
    dummy_data = Dict(
        Dates.DateTime("2020-01-01T08:00:00") => [5.0, 6, 7, 7, 7],
        Dates.DateTime("2020-01-01T08:30:00") => [9.0, 9, 9, 9, 8],
        Dates.DateTime("2020-01-01T09:00:00") => [6.0, 6, 5, 5, 4],
    )
    load = first(PSY.get_components(PSY.StandardLoad, sys))
    max_mw = PSY.get_max_active_power(load, PSY.u"MW")
    dummy_forecast = PSY.Deterministic(
        "max_active_power",
        Dict(k => v .* max_mw for (k, v) in dummy_data),
        Dates.Minute(5);
        PSB.natural_units("active_power", "MW")...,
    )
    PSY.add_time_series!(sys, load, dummy_forecast)
    return sys
end
