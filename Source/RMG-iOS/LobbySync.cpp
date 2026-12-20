#include "LobbySync.hpp"
#include "LobbyManifest.hpp"

#include <algorithm>
#include <utility>

namespace
{
void appendLE(std::string& s, std::uint64_t value, int size)
{
    for (int i = 0; i < size; ++i) s.push_back(static_cast<char>(value >> (8 * i)));
}
void appendBE(std::string& s, std::uint64_t value)
{
    for (int i = 7; i >= 0; --i) s.push_back(static_cast<char>(value >> (8 * i)));
}
std::uint64_t readLE(const std::string& s, std::size_t at, int size)
{
    std::uint64_t value = 0;
    for (int i = 0; i < size; ++i) value |= std::uint64_t(static_cast<unsigned char>(s[at+i])) << (8*i);
    return value;
}
std::uint64_t readBE(const std::string& s, std::size_t at)
{
    std::uint64_t value = 0;
    for (int i = 0; i < 8; ++i) value = (value << 8) | static_cast<unsigned char>(s[at+i]);
    return value;
}
std::string packet(unsigned char op, std::uint64_t sender, std::uint64_t hash, const std::string& payload = {})
{
    std::string out = "RMGK";
    out.push_back(static_cast<char>(op));
    appendBE(out, sender); appendLE(out, hash, 8); out += payload;
    return out;
}
}

LobbySync::LobbySync(std::uint64_t self, std::uint64_t host, std::vector<std::uint64_t> peers,
                     std::string manifest, Send send, Apply apply, std::uint64_t now)
    : self_(self), host_(host), hash_(lobbyManifestHash(manifest)), deadline_(now + 10000),
      manifest_(std::move(manifest)), send_(std::move(send)), apply_(std::move(apply))
{
    if (!self_ || !host_) { error_ = "Missing lobby identity."; return; }
    if (self_ != host_) return;
    for (auto peer : peers) if (peer != self_) pending_.insert(peer);
    const std::string whole = packet(6, self_, hash_, manifest_);
    constexpr std::size_t payload = 1000;
    if (whole.size() <= payload) outbound_.push_back(whole);
    else
    {
        const std::size_t count = (whole.size() + payload - 1) / payload;
        if (count > 2048 || whole.size() > 2 * 1024 * 1024) { error_ = "Match settings are too large."; return; }
        for (std::size_t i = 0; i < count; ++i)
        {
            std::string fragment = packet(8, self_, hash_);
            appendLE(fragment, i, 2); appendLE(fragment, count, 2); appendLE(fragment, whole.size(), 4);
            fragment += whole.substr(i * payload, payload);
            outbound_.push_back(std::move(fragment));
        }
    }
}

void LobbySync::receive(std::uint64_t peer, const std::string& input)
{
    if (done_ || !error_.empty() || input.size() < 21 || input.compare(0, 4, "RMGK") != 0 ||
        readBE(input, 5) != peer) return;
    const auto op = static_cast<unsigned char>(input[4]);
    const auto hash = readLE(input, 13, 8);
    if (self_ == host_)
    {
        if (op == 7 && hash == hash_) pending_.erase(peer);
        return;
    }
    if (peer != host_) return;
    if (op != 8) { accept(peer, input); return; }
    if (input.size() < 29 || input.size() - 29 > 1000) return;
    const auto index = readLE(input, 21, 2), count = readLE(input, 23, 2), total = readLE(input, 25, 4);
    if (!count || count > 2048 || index >= count || !total || total > 2 * 1024 * 1024 || input.size() == 29) return;
    if (fragmentHash_ != hash || fragments_.size() != count || fragmentTotal_ != total)
    {
        fragmentHash_ = hash; fragmentTotal_ = total; fragments_.assign(count, {});
    }
    fragments_[index] = input.substr(29);
    if (std::any_of(fragments_.begin(), fragments_.end(), [](const auto& f) { return f.empty(); })) return;
    std::string whole;
    whole.reserve(fragmentTotal_);
    for (const auto& fragment : fragments_) whole += fragment;
    if (whole.size() != fragmentTotal_ || whole.size() < 21 || readLE(whole, 13, 8) != fragmentHash_) return;
    accept(peer, whole);
}

void LobbySync::accept(std::uint64_t peer, const std::string& value)
{
    if (value.size() < 21 || value.compare(0, 4, "RMGK") != 0 ||
        static_cast<unsigned char>(value[4]) != 6 || readBE(value, 5) != host_) return;
    const auto expectedHash = readLE(value, 13, 8);
    const std::string manifest = value.substr(21);
    if (lobbyManifestHash(manifest) != expectedHash || !apply_(manifest))
    {
        error_ = "Could not apply the host's match settings."; return;
    }
    const auto ack = packet(7, self_, expectedHash);
    for (int i = 0; i < 8; ++i) send_(peer, ack);
    done_ = true;
}

void LobbySync::tick(std::uint64_t now)
{
    if (done_ || !error_.empty()) return;
    if (self_ == host_ && pending_.empty())
    {
        if (apply_(manifest_)) done_ = true;
        else error_ = "Could not apply match settings.";
    }
    else if (now >= deadline_) error_ = "Match settings synchronization timed out.";
    else if (self_ == host_ && now >= nextSend_)
    {
        for (auto peer : pending_) for (const auto& data : outbound_) send_(peer, data);
        nextSend_ = now + 100;
    }
}
