// SPDX-License-Identifier: MIT

pragma solidity 0.8.30;

import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

import {HubOwnable} from "./abstract/HubOwnable.sol";
import {UseFee} from "./abstract/UseFee.sol";
import {StrategyStorage} from "./abstract/StrategyStorage.sol";
import {StrategyInvestor} from "./abstract/StrategyInvestor.sol";
import {StrategyPositionManager} from "./abstract/StrategyPositionManager.sol";
import {ICall} from './interfaces/ICall.sol';
import {SubscriptionManager} from "./SubscriptionManager.sol";
import {LiquidityManager} from './LiquidityManager.sol';
import {VaultManager} from "./VaultManager.sol";
import {DollarCostAverage} from './DollarCostAverage.sol';

import {LiquidityStorage} from "./libraries/LiquidityStorage.sol";
import {ReferralStorage} from "./libraries/ReferralStorage.sol";

contract StrategyManager is StrategyStorage, HubOwnable, ICall {
    using SafeERC20 for IERC20;

    uint32 constant public MIN_STRATEGIST_LIQUIDITY_SPLIT_BP = 50 * ONE_HUNDRED_PERCENT_BP / 100; // 50%
    uint32 constant public MAX_LIQUIDITY_FEE_BP = 25 * ONE_HUNDRED_PERCENT_BP / 100; // 25%

    struct InitializeParams {
        address owner;
        address treasury;
        address strategyInvestor;
        address strategyPositionManager;
        IERC20 stable;
        SubscriptionManager subscriptionManager;
        DollarCostAverage dca;
        VaultManager vaultManager;
        LiquidityManager liquidityManager;
        UseFee buyProduct;
        uint8 maxHottestStrategies;
        uint32 strategistPercentage;
        uint32 hotStrategistPercentage;
        uint32 strategistRewardFeeSplitBP;
        uint32 referrerPercentage;
        uint referralDuration;
    }

    struct CreateStrategyParams {
        DcaInvestment[] dcaInvestments;
        VaultInvestment[] vaultInvestments;
        LiquidityInvestment[] liquidityInvestments;
        BuyInvestment[] buyInvestments;
        SubscriptionManager.Permit permit;
        bytes32 metadataHash;
    }

    struct InvestInProductParams {
        uint strategyId;
        uint amount;
        bytes[] swaps;
    }

    address public strategyInvestor;
    address public strategyPositionManager;

    event StrategyCreated(address strategist, uint strategyId, bytes32 metadataHash);
    event CollectedRewards(address user, address token, uint amount);
    event StrategistPercentagesUpdated(uint32 strategistPercentage, uint32 hotStrategistPercentage);
    event HottestStrategiesUpdated(uint[] strategies);
    event MaxHotStrategiesUpdated(uint8 max);

    // Liquidity
    event StrategistFeeSplitUpdated(uint32 strategistRewardFeeSplitBP); // TODO rename to resemble liquidity
    event LiquidityRewardFeeSet(uint strategyId, uint32 liquidityRewardFeeBP); // TODO remove merging it into the strategy creation event

    // Referrals
    event ReferralLinked(address referrer, address referred, uint deadline);
    event ReferralDurationUpdated(uint duration);
    event ReferrerPercentageUpdated(uint32 percentage);

    error Unauthorized();
    error LimitExceeded();
    error InvalidTotalPercentage();
    error InvalidInvestment();
    error PercentageTooHigh();
    error InvalidAmount();
    error FeeTooHigh();

    function initialize(InitializeParams calldata _initializeParams) external initializer {
        __Ownable_init(_initializeParams.owner);

        _setMaxHottestStrategies(_initializeParams.maxHottestStrategies);
        _setStrategistPercentages(_initializeParams.strategistPercentage, _initializeParams.hotStrategistPercentage);
        _setTreasury(_initializeParams.treasury);

        strategyInvestor = _initializeParams.strategyInvestor;
        strategyPositionManager = _initializeParams.strategyPositionManager;
        stable = _initializeParams.stable;
        subscriptionManager = _initializeParams.subscriptionManager;
        dca = _initializeParams.dca;
        vaultManager = _initializeParams.vaultManager;
        liquidityManager = _initializeParams.liquidityManager;
        buyProduct = _initializeParams.buyProduct;

        _updateStrategistRewardFeeSplitBP(_initializeParams.strategistRewardFeeSplitBP);
        _setReferralPercentage(_initializeParams.referrerPercentage);
        _setReferralDuration(_initializeParams.referralDuration);
    }

    function createStrategy(CreateStrategyParams memory _params) public virtual returns (uint strategyId) {
        uint investmentCount = _params.dcaInvestments.length + _params.vaultInvestments.length;

        if (!subscriptionManager.isSubscribed(msg.sender, _params.permit))
            revert Unauthorized();

        if (investmentCount > 20)
            revert LimitExceeded();

        uint8 dcaPercentage;
        uint8 vaultPercentage;
        uint8 liquidityPercentage;
        uint8 tokenPercentage;

        for (uint i; i < _params.dcaInvestments.length; ++i)
            dcaPercentage += _params.dcaInvestments[i].percentage;

        for (uint i; i < _params.vaultInvestments.length; ++i)
            vaultPercentage += _params.vaultInvestments[i].percentage;

        for (uint i; i < _params.liquidityInvestments.length; ++i)
            liquidityPercentage += _params.liquidityInvestments[i].percentage;

        for (uint i; i < _params.buyInvestments.length; ++i)
            tokenPercentage += _params.buyInvestments[i].percentage;

        if (dcaPercentage + vaultPercentage + liquidityPercentage + tokenPercentage != 100)
            revert InvalidTotalPercentage();

        strategyId = _strategies.length;

        Strategy storage strategy = _strategies.push();
        strategy.creator = msg.sender;
        strategy.percentages[PRODUCT_DCA] = dcaPercentage;
        strategy.percentages[PRODUCT_VAULTS] = vaultPercentage;
        strategy.percentages[PRODUCT_LIQUIDITY] = liquidityPercentage;
        strategy.percentages[PRODUCT_BUY] = tokenPercentage;

        // Assigning isn't possible because you can't convert an array of structs from memory to storage
        for (uint i; i < _params.dcaInvestments.length; ++i) {
            DcaInvestment memory dcaStrategy = _params.dcaInvestments[i];

            if (dcaStrategy.poolId >= dca.getPoolsLength())
                revert DollarCostAverage.InvalidPoolId();

            if (dcaStrategy.swaps == 0)
                revert DollarCostAverage.InvalidNumberOfSwaps();

            _dcaInvestmentsPerStrategy[strategyId].push(dcaStrategy);
        }

        for (uint i; i < _params.vaultInvestments.length; ++i) {
            VaultInvestment memory vaultStrategy = _params.vaultInvestments[i];

            _vaultInvestmentsPerStrategy[strategyId].push(vaultStrategy);
        }

        for (uint i; i < _params.liquidityInvestments.length; ++i) {
            LiquidityInvestment memory liquidityStrategy = _params.liquidityInvestments[i];

            if (
                liquidityStrategy.token0 >= liquidityStrategy.token1 ||
                liquidityStrategy.lowerBound >= liquidityStrategy.upperBound
            )
                revert InvalidInvestment();

            _liquidityInvestmentsPerStrategy[strategyId].push(liquidityStrategy);
        }

        for (uint i; i < _params.buyInvestments.length; ++i)
            _buyInvestmentsPerStrategy[strategyId].push(_params.buyInvestments[i]);

        emit StrategyCreated(msg.sender, strategyId, _params.metadataHash);
    }

    // TODO merge this function with create v1
    function createStrategyV2(
        CreateStrategyParams memory _params,
        uint32 _liquidityRewardFeeBP
    ) external virtual {
        _setLiquidityRewardFee(
            createStrategy(_params),
            _liquidityRewardFeeBP
        );
    }

    function _setLiquidityRewardFee(uint _strategyId, uint32 _liquidityRewardFeeBP) internal virtual {
        if (_liquidityRewardFeeBP > MAX_LIQUIDITY_FEE_BP)
            revert FeeTooHigh();

        LiquidityStorage.getLiquidityStruct().strategiesLiquidityFeeBP[_strategyId] = _liquidityRewardFeeBP;

        emit LiquidityRewardFeeSet(_strategyId, _liquidityRewardFeeBP);
    }

    function invest(StrategyInvestor.InvestParams calldata _params) external virtual {
        _makeDelegateCall(
            strategyInvestor,
            abi.encodeWithSelector(StrategyInvestor.invest.selector, _params)
        );
    }

    function investV2(StrategyInvestor.InvestParams calldata _params, address _referrer) external virtual {
        _setReferrer(_referrer);

        _makeDelegateCall(
            strategyInvestor,
            abi.encodeWithSelector(
                StrategyInvestor.invest.selector,
                _params
            )
        );
    }

    function investNativeV2(StrategyInvestor.InvestNativeParams calldata _params, address _referrer) external payable {
        _setReferrer(_referrer);

        _makeDelegateCall(
            strategyInvestor,
            abi.encodeWithSelector(
                StrategyInvestor.investNative.selector,
                _params
            )
        );
    }

    function closePosition(
        uint _positionId,
        StrategyPositionManager.LiquidityMinOutputs[] calldata _liquidityMinOutputs
    ) external virtual {
        _makeDelegateCall(
            strategyPositionManager,
            abi.encodeWithSelector(StrategyPositionManager.closePosition.selector, _positionId, _liquidityMinOutputs)
        );
    }

    function closePositionIgnoringSlippage(uint _positionId) public virtual {
        _makeDelegateCall(
            strategyPositionManager,
            abi.encodeWithSelector(StrategyPositionManager.closePosition.selector, _positionId, '')
        );
    }

    function collectPosition(uint _positionId) external virtual {
        _makeDelegateCall(
            strategyPositionManager,
            abi.encodeWithSelector(StrategyPositionManager.collectPosition.selector, _positionId)
        );
    }

    // @notice if too many positions are open, this can run out of gas
    function closeAllPositionsIgnoringSlippage() external virtual {
        Position[] memory positions = _positions[msg.sender];

        for (uint positionId = 0; positionId < positions.length; ++positionId) {
            if (!positions[positionId].closed)
                closePositionIgnoringSlippage(positionId);
        }
    }

    function collectRewards(address _token) public virtual {
        uint amount = getRewards(msg.sender, _token);

        if (amount == 0)
            return;

        LiquidityStorage.getLiquidityStruct().rewardBalances[msg.sender][_token] = 0;

        if (_token == address(stable)) {
            _strategistRewards[msg.sender] = 0;
            ReferralStorage.getReferralStruct().referrerRewards[msg.sender] = 0;
        }

        IERC20(_token).safeTransfer(msg.sender, amount);

        emit CollectedRewards(msg.sender, _token, amount);
    }

    function collectManyRewards(address[] memory _tokens) external virtual {
        for (uint i = 0; i < _tokens.length; ++i)
            collectRewards(_tokens[i]);
    }

    function getRewards(address _strategist, address _token) public virtual view returns (uint) {
        uint liquidityRewards = LiquidityStorage.getLiquidityStruct().rewardBalances[_strategist][_token];

        if (_token == address(stable)) {
            uint strategistRewards = _strategistRewards[_strategist];
            uint referrerRewards = ReferralStorage.getReferralStruct().referrerRewards[_strategist];

            return liquidityRewards + strategistRewards + referrerRewards;
        }

        return liquidityRewards;
    }

    /**
     * ----- Getters -----
     */

    function getStrategistRewards(address _strategist) external virtual view returns (uint) {
        return _strategistRewards[_strategist];
    }

    function getPositionsLength(address _investor) external virtual view returns (uint) {
        return _positions[_investor].length;
    }

    function getPosition(
        address _investor,
        uint _index
    ) external virtual view returns (Position memory) {
        return _positions[_investor][_index];
    }

    function getPositionInvestments(
        address _investor,
        uint _positionId
    ) external virtual view returns (
        uint[] memory dcaPositions,
        VaultPosition[] memory vaultPositions,
        LiquidityPosition[] memory liquidityPositions,
        BuyPosition[] memory buyPositions
    ) {
        return (
            _dcaPositionsPerPosition[_investor][_positionId],
            _vaultPositionsPerPosition[_investor][_positionId],
            _liquidityPositionsPerPosition[_investor][_positionId],
            _buyPositionsPerPosition[_investor][_positionId]
        );
    }

    function getPositions(address _investor) external virtual view returns (Position[] memory) {
        return _positions[_investor];
    }

    function getStrategyCreator(uint _strategyId) external virtual view returns (address) {
        return _strategies[_strategyId].creator;
    }

    function getStrategyInvestments(
        uint _strategyId
    ) external virtual view returns (
        DcaInvestment[] memory dcaInvestments,
        VaultInvestment[] memory vaultInvestments,
        LiquidityInvestment[] memory liquidityInvestments,
        BuyInvestment[] memory buyInvestments
    ) {
        return (
            _dcaInvestmentsPerStrategy[_strategyId],
            _vaultInvestmentsPerStrategy[_strategyId],
            _liquidityInvestmentsPerStrategy[_strategyId],
            _buyInvestmentsPerStrategy[_strategyId]
        );
    }

    function getStrategiesLength() external virtual view returns (uint) {
        return _strategies.length;
    }

    function getHotStrategies() external virtual view returns (uint[] memory) {
        return _hottestStrategiesArray;
    }

    function isHot(uint _strategyId) external virtual view returns (bool) {
        return _hottestStrategiesMapping[_strategyId];
    }

    function getStrategistRewardFeeSplitBP() external view returns (uint32) {
        return LiquidityStorage.getLiquidityStruct().strategistRewardFeeSplitBP;
    }

    function getLiquidityRewardFee(uint _strategyId) external view returns (uint32) {
        return LiquidityStorage.getLiquidityStruct().strategiesLiquidityFeeBP[_strategyId];
    }

    function getReferrerPercentage() external virtual view returns (uint32) {
        return ReferralStorage.getReferralStruct().referrerPercentage;
    }

    function getReferrerRewards(address _referrer) external virtual view returns (uint) {
        return ReferralStorage.getReferralStruct().referrerRewards[_referrer];
    }

    /**
     * ----- Internal functions -----
     */

    function _makeDelegateCall(
        address _target,
        bytes memory _callData
    ) internal returns (
        bytes memory
    ) {
        (bool success, bytes memory resultData) = _target.delegatecall(_callData);

        if (!success)
            revert LowLevelCallFailed(_target, "", resultData);

        return resultData;
    }

    function _setReferrer(address _referrer) internal virtual {
        ReferralStorage.ReferralStruct storage referralStorage = ReferralStorage.getReferralStruct();

        // return if user is not a new investor
        if (referralStorage.investedBefore[msg.sender])
            return;

        referralStorage.investedBefore[msg.sender] = true;

        // ignores zero address and self-referral
        if (_referrer == address(0) || _referrer == msg.sender)
            return;

        uint deadline = block.timestamp + referralStorage.referralDuration;

        referralStorage.referrals[msg.sender] = _referrer;
        referralStorage.referralDeadlines[msg.sender] = deadline;

        emit ReferralLinked(_referrer, msg.sender, deadline);
    }

    /**
     * ----- Contract management -----
     */

    function setStrategistPercentages(
        uint32 _strategistPercentage,
        uint32 _hotStrategistPercentage
    ) public virtual onlyOwner {
        _setStrategistPercentages(_strategistPercentage, _hotStrategistPercentage);
    }

    function _setStrategistPercentages(
        uint32 _strategistPercentage,
        uint32 _hotStrategistPercentage
    ) internal virtual {
        if (_strategistPercentage > 100 || _hotStrategistPercentage > 100)
            revert PercentageTooHigh();

        strategistPercentage = _strategistPercentage;
        hotStrategistPercentage = _hotStrategistPercentage;

        emit StrategistPercentagesUpdated(_strategistPercentage, _hotStrategistPercentage);
    }

    function setMaxHottestStrategies(uint8 _maxHottestStrategies) external virtual onlyOwner {
        _setMaxHottestStrategies(_maxHottestStrategies);
    }

    function _setMaxHottestStrategies(uint8 _maxHottestStrategies) internal virtual {
        maxHottestStrategies = _maxHottestStrategies;

        emit MaxHotStrategiesUpdated(_maxHottestStrategies);
    }

    function setHottestStrategies(uint[] calldata _strategyIds) external virtual onlyOwner {
        if (_strategyIds.length > maxHottestStrategies)
            revert LimitExceeded();

        for (uint i; i < _hottestStrategiesArray.length; ++i)
            _hottestStrategiesMapping[_hottestStrategiesArray[i]] = false;

        for (uint i; i < _strategyIds.length; ++i)
            _hottestStrategiesMapping[_strategyIds[i]] = true;

        _hottestStrategiesArray = _strategyIds;

        emit HottestStrategiesUpdated(_strategyIds);
    }

    function updateStrategistRewardFeeSplitBP(uint32 _strategistRewardFeeSplitBP) external onlyOwner {
        _updateStrategistRewardFeeSplitBP(_strategistRewardFeeSplitBP);
    }

    function _updateStrategistRewardFeeSplitBP(uint32 _strategistRewardFeeSplitBP) internal {
        if (
            _strategistRewardFeeSplitBP < MIN_STRATEGIST_LIQUIDITY_SPLIT_BP ||
            _strategistRewardFeeSplitBP > ONE_HUNDRED_PERCENT_BP
        )
            revert InvalidAmount();

        LiquidityStorage.getLiquidityStruct().strategistRewardFeeSplitBP = _strategistRewardFeeSplitBP;

        emit StrategistFeeSplitUpdated(_strategistRewardFeeSplitBP);
    }

    function setReferrerPercentage(uint32 _referrerPercentage) public virtual onlyOwner {
        _setReferralPercentage(_referrerPercentage);
    }

    function _setReferralPercentage(uint32 _referrerPercentage) internal {
        if (_referrerPercentage > 100)
            revert PercentageTooHigh();

        ReferralStorage.getReferralStruct().referrerPercentage = _referrerPercentage;

        emit ReferrerPercentageUpdated(_referrerPercentage);
    }

    function setReferralDuration(uint32 _referralDuration) public virtual onlyOwner {
        _setReferralDuration(_referralDuration);
    }

    function _setReferralDuration(uint _referralDuration) internal {
        ReferralStorage.getReferralStruct().referralDuration = _referralDuration;

        emit ReferralDurationUpdated(_referralDuration);
    }
}
