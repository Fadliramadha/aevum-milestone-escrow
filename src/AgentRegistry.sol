// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/// @title AgentRegistry
/// @notice Minimal on-chain agent identity + reputation registry aligned with
///         ERC-8004 ("Trustless Agents", EIP-8004).
/// @dev ERC-8004 defines three registries (Identity, Reputation, Validation).
///      QDay documents agent registration / x402 as "coming" (FAQ section 5),
///      and no official ERC-8004 registry deployment on Aevum testnet (chain
///      44005) was published as of 2026-11-19. This contract therefore ships
///      the Identity + Reputation subset with the EIP-8004 function names and
///      semantics, so the escrow can reference agent identities today and the
///      deployment can be swapped for the official registries when they go
///      live — without changing the escrow's agent-scoping model.
///      Validation Registry is intentionally out of scope for this version.
contract AgentRegistry {
    struct Agent {
        address owner;
        string agentURI; // EIP-8004: off-chain agent profile (e.g. agent.json)
        uint256 registeredAt;
    }

    struct Feedback {
        address client;
        int256 value; // e.g. -100..100, or 0..100 depending on tag convention
        uint8 valueDecimals;
        bytes32 tag1;
        bytes32 tag2;
        string endpoint;
        string feedbackURI;
        bytes32 feedbackHash;
        uint256 createdAt;
    }

    uint256 public nextAgentId = 1;
    mapping(uint256 => Agent) public agents;
    mapping(uint256 => Feedback[]) internal _feedback;

    event AgentRegistered(uint256 indexed agentId, address indexed owner, string agentURI);
    event AgentURIUpdated(uint256 indexed agentId, string agentURI);
    event FeedbackGiven(
        uint256 indexed agentId, address indexed client, int256 value, bytes32 tag1, bytes32 tag2
    );

    /// @notice Register a new agent identity. Mirrors EIP-8004 `register(string)`.
    function register(string calldata agentURI) external returns (uint256 agentId) {
        agentId = nextAgentId++;
        agents[agentId] = Agent({owner: msg.sender, agentURI: agentURI, registeredAt: block.timestamp});
        emit AgentRegistered(agentId, msg.sender, agentURI);
    }

    /// @notice Update the agent profile URI. Owner only.
    function setAgentURI(uint256 agentId, string calldata agentURI) external {
        require(agents[agentId].owner == msg.sender, "not agent owner");
        agents[agentId].agentURI = agentURI;
        emit AgentURIUpdated(agentId, agentURI);
    }

    /// @notice Publish a reputation signal. Mirrors EIP-8004 `giveFeedback`.
    /// @dev Agent owners cannot review their own agent.
    ///      `value` is enforced to the documented -100..100 convention (A9a).
    function giveFeedback(
        uint256 agentId,
        int256 value,
        uint8 valueDecimals,
        bytes32 tag1,
        bytes32 tag2,
        string calldata endpoint,
        string calldata feedbackURI,
        bytes32 feedbackHash
    ) external {
        require(agents[agentId].owner != address(0), "unknown agent");
        require(agents[agentId].owner != msg.sender, "cannot review own agent");
        // A9a: enforce the -100..100 convention documented on the Feedback
        // struct, so one absurd review cannot skew the mean or overflow the
        // sum in getSummary.
        require(value >= -100 && value <= 100, "value out of range");
        _feedback[agentId].push(
            Feedback({
                client: msg.sender,
                value: value,
                valueDecimals: valueDecimals,
                tag1: tag1,
                tag2: tag2,
                endpoint: endpoint,
                feedbackURI: feedbackURI,
                feedbackHash: feedbackHash,
                createdAt: block.timestamp
            })
        );
        emit FeedbackGiven(agentId, msg.sender, value, tag1, tag2);
    }

    /// @notice Read a reputation summary, filtered to reviewers the caller trusts.
    /// @dev Mirrors EIP-8004 `getSummary(agentId, clientAddresses, ...)`.
    ///      Returns the count of matching reviews and their mean value.
    ///      `clientAddresses` MUST be non-empty (per EIP-8004).
    ///      Reviews only count if the caller puts the reviewer in its trusted
    ///      list (A9b/A9c): untrusted/sybil reviews are invisible to the caller.
    function getSummary(uint256 agentId, address[] calldata clientAddresses)
        external
        view
        returns (uint256 matchingReviews, int256 meanValue)
    {
        require(clientAddresses.length > 0, "client list empty");
        uint256 count = 0;
        int256 sum = 0;
        for (uint256 i = 0; i < _feedback[agentId].length; i++) {
            for (uint256 j = 0; j < clientAddresses.length; j++) {
                if (_feedback[agentId][i].client == clientAddresses[j]) {
                    count++;
                    sum += _feedback[agentId][i].value;
                    break;
                }
            }
        }
        if (count == 0) return (0, 0);
        return (count, sum / int256(count));
    }

    function agentExists(uint256 agentId) external view returns (bool) {
        return agents[agentId].owner != address(0);
    }

    function feedbackCount(uint256 agentId) external view returns (uint256) {
        return _feedback[agentId].length;
    }
}
