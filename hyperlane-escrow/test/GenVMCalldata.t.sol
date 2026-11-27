// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {Test} from "forge-std/Test.sol";
import {GenVMCalldata} from "../src/GenVMCalldata.sol";

/// Expected bytes come from genlayer-js 2.2.0's own encoder:
///   abi.calldata.encode(abi.calldata.makeCalldataObject("rule", [new CalldataAddress(a), body]))
///   abi.transactions.serialize([calldata, false])
contract GenVMCalldataTest is Test {
    address constant A = 0x1111111111111111111111111111111111111111;

    function test_smallBodyMatchesGenLayerJs() public pure {
        bytes memory cd = GenVMCalldata.callWithAddressAndBytes("rule", A, hex"deadbeef");
        assertEq(cd, hex"16002472756c6504617267731518111111111111111111111111111111111111111123deadbeef");
        assertEq(
            GenVMCalldata.transactionData(cd, false),
            hex"e9a716002472756c6504617267731518111111111111111111111111111111111111111123deadbeef00"
        );
    }

    function test_longBodyMatchesGenLayerJs() public pure {
        bytes memory body = new bytes(300);
        for (uint256 i = 0; i < 300; i++) body[i] = bytes1(uint8(i));
        bytes memory cd = GenVMCalldata.callWithAddressAndBytes("rule", A, body);
        // Header: 2-byte ULEB128 length for the bytes, then RLP long-string and long-list prefixes.
        assertEq(
            bytes.concat(hex"16002472756c65046172677315181111111111111111111111111111111111111111e312", body), cd
        );
        assertEq(GenVMCalldata.transactionData(cd, false), bytes.concat(hex"f90154b90150", cd, hex"00"));
    }

    function test_integerVectors() public pure {
        assertEq(GenVMCalldata.uint_(7), hex"39");
        assertEq(GenVMCalldata.uint_(300), hex"e112");
    }
}
