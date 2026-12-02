# Money injection, destruction, and equal-distribution adaptations.
#
# `TOTAL` splits a total amount equally among alive actors. `PER_ACTOR` applies
# the amount to each actor. `HALF_BALANCE` destroys half of each balance.
# `one_time` adaptations run at period 1 only.

function _sweep_inject!(state::SimState, amount::Money)
    targets = alive_count(state)
    targets <= 0 && return nothing
    share, remainder = split_amount(amount, targets)
    given = 0
    for i in eachindex(state.wealth)
        is_alive(state, i) || continue
        state.wealth[i] += share
        state.step_income[i] += share
        if given < remainder.value
            state.wealth[i] += Money(1)
            state.step_income[i] += Money(1)
            given += 1
        end
    end
    return nothing
end

function _sweep_destroy!(state::SimState, amount::Money)
    targets = alive_count(state)
    targets <= 0 && return nothing
    share, remainder = split_amount(amount, targets)
    given = 0
    for i in eachindex(state.wealth)
        is_alive(state, i) || continue
        take = min(share, max(state.wealth[i], MONEY_ZERO))
        state.wealth[i] -= take
        if given < remainder.value && state.wealth[i] > MONEY_ZERO
            extra = min(Money(1), state.wealth[i])
            state.wealth[i] -= extra
            given += 1
        end
    end
    return nothing
end

function _per_actor_inject!(state::SimState, amount::Money)
    amount <= MONEY_ZERO && return nothing
    for i in eachindex(state.wealth)
        is_alive(state, i) || continue
        state.wealth[i] += amount
        state.step_income[i] += amount
    end
    return nothing
end

function _per_actor_destroy!(state::SimState, amount::Money)
    amount <= MONEY_ZERO && return nothing
    for i in eachindex(state.wealth)
        is_alive(state, i) || continue
        state.wealth[i] -= min(amount, max(state.wealth[i], MONEY_ZERO))
    end
    return nothing
end

function _half_balance_destroy!(state::SimState)
    for i in eachindex(state.wealth)
        is_alive(state, i) || continue
        state.wealth[i] -= Money(div_round_nearest(max(state.wealth[i], MONEY_ZERO).value, 2))
    end
    return nothing
end

"""
    equal_money_distribution!(state, money, period)

Set every alive actor's balance to the mean of the SuMSy-adjusted money stock.
Any rounding remainder is destroyed, matching the legacy helper.
"""
function equal_money_distribution!(state::SimState, money::AbstractMoneyModel,
                                   period::Int)
    targets = alive_count(state)
    targets <= 0 && return nothing

    total = MONEY_ZERO
    for i in eachindex(state.wealth)
        is_alive(state, i) || continue
        total += pending_sumsy_assets(state, i, period, money)
    end
    share = Money(div_round_nearest(total.value, targets))

    for i in eachindex(state.wealth)
        is_alive(state, i) || continue
        state.wealth[i] = share
    end
    return nothing
end

"""
    _adaptation_due(one_time, interval, period)

One-time actions run at period 1; periodic actions every `interval` steps.
"""
@inline function _adaptation_due(one_time::Bool, interval::Int, period::Int)
    one_time && return period == 1
    return interval > 0 && mod(period, interval) == 0
end

"""
    apply_adaptation!(state, action, money, period)

Apply one action when it is due. Add an action by defining a method.
"""
function apply_adaptation!(state::SimState, action::InjectTotal,
                           money::AbstractMoneyModel, period::Int)
    _adaptation_due(action.one_time, action.interval, period) &&
        _sweep_inject!(state, action.amount)
    return nothing
end

function apply_adaptation!(state::SimState, action::InjectPerActor,
                           money::AbstractMoneyModel, period::Int)
    _adaptation_due(action.one_time, action.interval, period) &&
        _per_actor_inject!(state, action.amount)
    return nothing
end

function apply_adaptation!(state::SimState, action::DestroyTotal,
                           money::AbstractMoneyModel, period::Int)
    _adaptation_due(action.one_time, action.interval, period) &&
        _sweep_destroy!(state, action.amount)
    return nothing
end

function apply_adaptation!(state::SimState, action::DestroyPerActor,
                           money::AbstractMoneyModel, period::Int)
    _adaptation_due(action.one_time, action.interval, period) &&
        _per_actor_destroy!(state, action.amount)
    return nothing
end

function apply_adaptation!(state::SimState, action::DestroyHalf,
                           money::AbstractMoneyModel, period::Int)
    _adaptation_due(action.one_time, 0, period) &&
        _half_balance_destroy!(state)
    return nothing
end

function apply_adaptation!(state::SimState, action::EqualDistribution,
                           money::AbstractMoneyModel, period::Int)
    interval = action.interval > 0 ? action.interval : money_interval(money)
    if interval > 0 && mod(period, interval) == 0
        equal_money_distribution!(state, money, period)
    end
    return nothing
end

"""
    adaptations_step!(state, schedule, money, period)

Apply the schedule's actions in order. Disabled actions are no-ops. The tuple
is walked recursively so every action keeps its concrete type; a plain
`for` loop over a heterogeneous tuple lowers to a dynamic call that WasmTarget
cannot compile.
"""
function adaptations_step!(state::SimState, schedule::AdaptationSchedule,
                           money::AbstractMoneyModel, period::Int)
    _apply_actions!(state, schedule.actions, money, period)
    return nothing
end

_apply_actions!(state::SimState, ::Tuple{}, money::AbstractMoneyModel,
                period::Int) = nothing

function _apply_actions!(state::SimState, actions::Tuple{A, Vararg},
                         money::AbstractMoneyModel, period::Int) where {A}
    action = first(actions)
    action.enabled && apply_adaptation!(state, action, money, period)
    _apply_actions!(state, Base.tail(actions), money, period)
    return nothing
end

export adaptations_step!, apply_adaptation!, equal_money_distribution!
