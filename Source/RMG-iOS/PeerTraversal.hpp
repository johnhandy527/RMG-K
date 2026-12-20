#pragma once

#include <cstdint>
#include <functional>
#include <string>

// The existing desktop connect-code protocol, independent of the UI and socket.
class PeerTraversal
{
public:
    using Send = std::function<void(const std::string&)>;
    using Punch = std::function<void(const std::string&, int, const std::string&)>;
    using Connect = std::function<bool(const std::string&, int)>;
    using SaveIdentity = std::function<void(const std::string&, const std::string&)>;

    PeerTraversal(Send send, Punch punch, Connect connect, SaveIdentity save);
    static std::string normalizeCode(const std::string& code);
    void host(std::string code, std::string ownerToken, std::uint64_t now);
    bool join(const std::string& code, std::uint64_t now);
    void receive(const std::string& packet, std::uint64_t now);
    void tick(std::uint64_t now, bool connected);
    void close();
    const std::string& code() const { return code_; }
    const std::string& error() const { return error_; }
    bool isOpen() const { return !liveToken_.empty(); }

private:
    void sendCommand(const std::string& command);
    Send send_;
    Punch punch_;
    Connect connect_;
    SaveIdentity save_;
    bool host_ = false;
    bool active_ = false;
    bool suspended_ = false;
    std::string code_, ownerToken_, liveToken_, peerIp_, peerToken_, error_;
    int peerPort_ = 0, claimAttempts_ = 0;
    std::uint64_t nextSend_ = 0, deadline_ = 0, nextPunch_ = 0, peerDeadline_ = 0;
};
