import { expect } from 'chai'
import { loadFixture } from '@nomicfoundation/hardhat-toolbox/network-helpers'
import { StrategyManager__v2 } from '@src/typechain'
import { baseStrategyManagerFixture } from './fixtures/base.fixture'

// => setStrategistPercentages
//      => reverts if percentage is greater than 100
//      => sets strategist and hot strategist percentages when valid
//      => accepts boundary values up to 100
//      => emits StrategistPercentagesUpdated with both values
// => setReferrerPercentage
//      => when referrer percentage is greater than 100
//          => then reverts with PercentageTooHigh
//      => when referrer percentage is less than or equal to 100
//          => then sets referrer percentage to 99
//          => then sets referrer percentage to 100
//          => then emits ReferrerPercentageUpdated
// => setHotStrategistPercentage
//      => when hot strategy percentage is greater than 100
//          => then reverts with PercentageTooHigh
//      => when hot strategy percentage is less than or equal to 100
//          => then sets hot strategy percentage to 99
//          => then sets hot strategy percentage to 100
//          => then emits event HotStrategistPercentageUpdated
// => setHottestStrategies
//      => when list of strategies is larger than max hottest strategies
//          => then reverts with LimitExceeded
//      => when list of strategies is smaller than max hottest strategies
//          => then sets old strategies to not hot
//          => then sets the new strategies to hot
//          => then emits HottestStrategiesUpdated
// => setMaxHottestStrategies
//      => should set max strategy hot strategy
//      => should emit MaxHotStrategiesUpdated
describe('StrategyManager#setters', () => {
    let strategyManager: StrategyManager__v2

    beforeEach(async () => ({ strategyManager } = await loadFixture(baseStrategyManagerFixture)))

    describe('#setStrategistPercentages', () => {
        it('reverts if percentage is greater than 100', async () => {
            await expect(strategyManager.setStrategistPercentages(101n, 50n))
                .to.revertedWithCustomError(strategyManager, 'PercentageTooHigh')

            await expect(strategyManager.setStrategistPercentages(50n, 101n))
                .to.revertedWithCustomError(strategyManager, 'PercentageTooHigh')
        })

        it('sets strategist and hot strategist percentages when valid', async () => {
            await strategyManager.setStrategistPercentages(99n, 88n)

            await expect(strategyManager.strategistPercentage()).to.become(99n)
            await expect(strategyManager.hotStrategistPercentage()).to.become(88n)
        })

        it('accepts boundary values up to 100', async () => {
            await strategyManager.setStrategistPercentages(100n, 100n)

            await expect(strategyManager.strategistPercentage()).to.become(100n)
            await expect(strategyManager.hotStrategistPercentage()).to.become(100n)
        })

        it('emits StrategistPercentagesUpdated with both values', async () => {
            const tx = await strategyManager.setStrategistPercentages(10n, 20n)

            await expect(tx)
                .to.emit(strategyManager, 'StrategistPercentagesUpdated')
                .withArgs(10n, 20n)
        })
    })

    describe('#setReferrerPercentage', () => {
        describe('when referrer percentage is greater than 100', () => {
            it('then reverts with PercentageTooHigh', async () => {
                const newPercentage = 101n

                await expect(strategyManager.setReferrerPercentage(newPercentage))
                    .to.revertedWithCustomError(strategyManager, 'PercentageTooHigh')
            })
        })

        describe('when referrer percentage is less than or equal to 100', () => {
            it('then set referrer percentage to 99', async () => {
                const newPercentage = 99n

                await strategyManager.setReferrerPercentage(newPercentage)

                await expect(strategyManager.referrerPercentage()).to.become(newPercentage)
            })

            it('then sets referrer percentage to 100 ', async () => {
                const newPercentage = 100n

                await strategyManager.setReferrerPercentage(newPercentage)

                await expect(strategyManager.referrerPercentage()).to.become(newPercentage)
            })

            it('then emits ReferrerPercentageUpdated', async () => {
                const newPercentage = 10n

                await expect(strategyManager.setReferrerPercentage(newPercentage))
                    .to.emit(strategyManager, 'ReferrerPercentageUpdated')
                    .withArgs(newPercentage)
            })
        })
    })

    describe('#setHottestStrategies', () => {
        describe('when list of strategies is larger than max hottest strategies', () => {
            it('then revert with LimitExceeded', async () => {
                const strategyIds = new Array(11).fill(0).map((_, index) => index)

                const tx = strategyManager.setHottestStrategies(strategyIds)

                await expect(tx).to.revertedWithCustomError(strategyManager, 'LimitExceeded')
            })
        })

        describe('when list of strategies is smaller than max hottest strategies', () => {
            const strategyIds = new Array(10).fill(0).map((_, index) => index)
            const newHottest = strategyIds.map(id => id + 10)

            it('then sets old strategies to not hot', async () => {
                await strategyManager.setHottestStrategies(strategyIds)
                await strategyManager.setHottestStrategies(newHottest)

                await Promise.all(strategyIds.map(async id =>
                    expect(await strategyManager.isHot(id)).to.be.false))
            })

            it('then sets the new strategies to hot', async () => {
                await strategyManager.setHottestStrategies(newHottest)

                await Promise.all(newHottest.map(async id =>
                    expect(await strategyManager.isHot(id)).to.be.true))
            })

            it('then emits HottestStrategiesUpdated', async () => {
                const tx = strategyManager.setHottestStrategies(strategyIds)

                await expect(tx)
                    .to.emit(strategyManager, 'HottestStrategiesUpdated')
                    .withArgs(strategyIds)
            })
        })
    })

    describe('#setMaxHottestStrategies', () => {
        it('should set max strategy hot strategy', async () => {
            const newMax = 100n

            await strategyManager.setMaxHottestStrategies(newMax)
            await expect(strategyManager.maxHottestStrategies()).to.become(newMax)
        })

        it('should emit MaxHotStrategiesUpdated', async () => {
            const newMax = 100n
            const tx = strategyManager.setMaxHottestStrategies(newMax)

            await expect(tx)
                .to.emit(strategyManager, 'MaxHotStrategiesUpdated')
                .withArgs(newMax)
        })
    })
})
