// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "@openzeppelin/contracts/proxy/transparent/ProxyAdmin.sol";
import "@openzeppelin/contracts/proxy/transparent/TransparentUpgradeableProxy.sol";

contract ServiceProxy is TransparentUpgradeableProxy {
    // TVM 兼容: 使用 storage variable 替代 immutable
    ProxyAdmin public proxyAdmin;

    /**
     * @dev Complete all deployments in one step in constructor
     */
    constructor(
        address logicImplementation,
        bytes memory initData
    ) TransparentUpgradeableProxy(
        logicImplementation,
        address(new ProxyAdmin()), // Deploy ProxyAdmin in constructor
        initData
    ) {
        // Get ProxyAdmin deployed in parent constructor
        proxyAdmin = ProxyAdmin(_getAdmin());

        // Lock upgrade authority in the proxy until SplitWalletV4.activate
        // transfers ProxyAdmin ownership to the MPC manager.
        proxyAdmin.transferOwnership(address(this));
    }

    /**
     * @dev Get admin address (override to return correct interface type)
     */
    function getProxyAdmin() external view returns (address) {
        return _getAdmin();
    }
}
