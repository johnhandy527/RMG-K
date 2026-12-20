#pragma once

#include <cstdint>
#include <functional>
#include <set>
#include <string>
#include <vector>

// Desktop lobby pre-match manifest framing over the existing ICE channel.
class LobbySync
{
public:
    using Send = std::function<void(std::uint64_t, const std::string&)>;
    using Apply = std::function<bool(const std::string&)>;
    LobbySync(std::uint64_t self, std::uint64_t host, std::vector<std::uint64_t> peers,
              std::string manifest, Send send, Apply apply, std::uint64_t now);
    void receive(std::uint64_t peer, const std::string& packet);
    void tick(std::uint64_t now);
    bool done() const { return done_; }
    const std::string& error() const { return error_; }

private:
    void accept(std::uint64_t peer, const std::string& packet);
    std::uint64_t self_, host_, hash_, deadline_, nextSend_ = 0, fragmentHash_ = 0;
    std::size_t fragmentTotal_ = 0;
    std::set<std::uint64_t> pending_;
    std::string manifest_, error_;
    std::vector<std::string> outbound_, fragments_;
    Send send_;
    Apply apply_;
    bool done_ = false;
};
