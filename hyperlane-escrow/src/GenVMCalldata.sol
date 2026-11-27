// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

/// @title Calldata for a GenLayer intelligent contract call, built on chain
/// @notice GenVM calldata is a map {"": method, "args": [...]} in GenLayer's own encoding
///         (genlayer-js src/abi/calldata/encoder.ts). Each value starts with a ULEB128 header
///         `(n << 3) | type`, where n is the value or length:
///         1 positive integer, 3 bytes, 4 string, 5 array, 6 map; 0x18 + 20 bytes is an address.
///         Map keys are written as ULEB128 length + UTF-8, sorted. A transaction carries
///         RLP([calldata, leaderOnly]).
library GenVMCalldata {
    uint256 private constant TYPE_POSITIVE_INT = 1;
    uint256 private constant TYPE_BYTES = 3;
    uint256 private constant TYPE_STRING = 4;
    uint256 private constant TYPE_ARRAY = 5;
    uint256 private constant TYPE_MAP = 6;
    bytes1 private constant ADDRESS = 0x18;

    /// {"": method, "args": [address, bytes]}
    function callWithAddressAndBytes(string memory method, address a, bytes memory b)
        internal
        pure
        returns (bytes memory)
    {
        return bytes.concat(
            uleb128((2 << 3) | TYPE_MAP),
            uleb128(0), // key ""
            str(method),
            uleb128(4),
            "args",
            uleb128((2 << 3) | TYPE_ARRAY),
            ADDRESS,
            bytes20(a),
            uleb128((b.length << 3) | TYPE_BYTES),
            b
        );
    }

    /// RLP([calldata, leaderOnly]) as ConsensusMain expects in txCalldata.
    function transactionData(bytes memory calldata_, bool leaderOnly) internal pure returns (bytes memory) {
        bytes memory payload = bytes.concat(rlpString(calldata_), leaderOnly ? bytes1(0x01) : bytes1(0x00));
        return bytes.concat(rlpLength(payload.length, 0xc0), payload);
    }

    function str(string memory s) internal pure returns (bytes memory) {
        return bytes.concat(uleb128((bytes(s).length << 3) | TYPE_STRING), bytes(s));
    }

    function uint_(uint256 v) internal pure returns (bytes memory) {
        return uleb128((v << 3) | TYPE_POSITIVE_INT);
    }

    function uleb128(uint256 v) internal pure returns (bytes memory out) {
        out = new bytes(37); // ceil(256 / 7)
        uint256 n;
        do {
            uint256 b = v & 0x7f;
            v >>= 7;
            if (v != 0) b |= 0x80;
            out[n++] = bytes1(uint8(b));
        } while (v != 0);
        assembly {
            mstore(out, n)
        }
    }

    function rlpString(bytes memory s) internal pure returns (bytes memory) {
        if (s.length == 1 && uint8(s[0]) < 0x80) return s;
        return bytes.concat(rlpLength(s.length, 0x80), s);
    }

    function rlpLength(uint256 len, uint8 offset) internal pure returns (bytes memory) {
        if (len < 56) return abi.encodePacked(uint8(offset + len));
        uint256 lenLen;
        for (uint256 x = len; x != 0; x >>= 8) lenLen++;
        bytes memory be = new bytes(lenLen);
        for (uint256 i = 0; i < lenLen; i++) {
            be[lenLen - 1 - i] = bytes1(uint8(len >> (8 * i)));
        }
        return bytes.concat(abi.encodePacked(uint8(offset + 55 + lenLen)), be);
    }
}
