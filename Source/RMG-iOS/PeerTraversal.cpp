#include "PeerTraversal.hpp"

#include <algorithm>
#include <cctype>
#include <utility>
#include <vector>

namespace
{
constexpr char protocol[] = "N02TRAV1|";

std::vector<std::string> split(const std::string& value)
{
    std::vector<std::string> parts;
    std::size_t start = 0;
    while (parts.size() < 8)
    {
        const auto end = value.find('|', start);
        parts.push_back(value.substr(start, end - start));
        if (end == std::string::npos) break;
        start = end + 1;
    }
    return parts;
}

bool validToken(const std::string& token)
{
    return !token.empty() && token.size() <= 256 && token.find_first_of("|\r\n\0", 0, 4) == std::string::npos;
}

bool endpoint(const std::string& ip, const std::string& portText, int& port)
{
    if (ip.empty() || ip.size() > 45 || portText.empty() || portText.size() > 5 ||
        !std::all_of(portText.begin(), portText.end(), [](unsigned char c) { return std::isdigit(c); }))
        return false;
    port = std::stoi(portText);
    return port > 0 && port <= 65535;
}
}

PeerTraversal::PeerTraversal(Send send, Punch punch, Connect connect, SaveIdentity save)
    : send_(std::move(send)), punch_(std::move(punch)), connect_(std::move(connect)), save_(std::move(save)) {}

std::string PeerTraversal::normalizeCode(const std::string& input)
{
    std::string code;
    for (unsigned char c : input)
        if (!std::isspace(c)) code.push_back(static_cast<char>(std::toupper(c)));
    std::size_t letters = 0;
    while (letters < code.size() && code[letters] >= 'A' && code[letters] <= 'Z') ++letters;
    if (letters < 3 || letters > 4) return {};
    auto digits = code.substr(letters);
    if (!digits.empty() && (digits[0] == '@' || digits[0] == '#' || digits[0] == '-' || digits[0] == '_'))
        digits.erase(0, 1);
    if (digits.empty() || digits.size() > 3 ||
        !std::all_of(digits.begin(), digits.end(), [](unsigned char c) { return std::isdigit(c); }))
        return {};
    return code.substr(0, letters) + "@" + std::to_string(std::stoi(digits));
}

void PeerTraversal::sendCommand(const std::string& command) { send_(std::string(protocol) + command); }

void PeerTraversal::host(std::string code, std::string ownerToken, std::uint64_t now)
{
    close();
    host_ = active_ = true;
    code_ = normalizeCode(code);
    ownerToken_ = std::move(ownerToken);
    if (code_.empty() || !validToken(ownerToken_)) { code_.clear(); ownerToken_.clear(); }
    nextSend_ = now;
    tick(now, false);
}

bool PeerTraversal::join(const std::string& code, std::uint64_t now)
{
    close();
    code_ = normalizeCode(code);
    if (code_.empty()) return false;
    host_ = false;
    active_ = true;
    deadline_ = now + 15000;
    nextSend_ = now;
    tick(now, false);
    return true;
}

void PeerTraversal::receive(const std::string& packet, std::uint64_t now)
{
    if (!active_ || packet.size() > 2048 || packet.rfind(protocol, 0) != 0) return;
    std::string message = packet;
    if (!message.empty() && message.back() == '\0') message.pop_back();
    if (message.find('\0') != std::string::npos) return;
    const auto p = split(message);
    if (p.size() < 2) return;
    if (host_ && p[1] == "CLAIMOK" && p.size() >= 4)
    {
        const auto code = normalizeCode(p[2]);
        if (code.empty() || !validToken(p[3])) return;
        code_ = code; ownerToken_ = p[3]; liveToken_.clear(); error_.clear(); claimAttempts_ = 0;
        save_(code_, ownerToken_);
        sendCommand("CLAIMACK|" + ownerToken_);
        sendCommand("HOSTOPEN|" + ownerToken_);
        nextSend_ = now + 2000;
    }
    else if (host_ && p[1] == "HOSTOK" && p.size() >= 6)
    {
        if (normalizeCode(p[2]) != code_ || !validToken(p[3])) return;
        liveToken_ = p[3]; error_.clear(); nextSend_ = now + 10000;
    }
    else if (!host_ && p[1] == "HOST" && p.size() >= 5)
    {
        int port = 0;
        if (!validToken(p[2]) || !endpoint(p[3], p[4], port)) return;
        peerToken_ = p[2]; peerIp_ = p[3]; peerPort_ = port;
        punch_(peerIp_, peerPort_, peerToken_);
        connect_(peerIp_, peerPort_);
        nextPunch_ = now + 1000;
    }
    else if (host_ && p[1] == "PEER" && p.size() >= 5)
    {
        int port = 0;
        if (liveToken_.empty() || p[2] != liveToken_ || !endpoint(p[3], p[4], port)) return;
        peerToken_ = p[2]; peerIp_ = p[3]; peerPort_ = port; peerDeadline_ = now + 15000;
        punch_(peerIp_, peerPort_, peerToken_);
        nextPunch_ = now + 1000;
    }
    else if (p[1] == "ERR" && p.size() >= 3)
    {
        if (host_ && p[2] == "NOSESSION") { liveToken_.clear(); nextSend_ = now; }
        else if (host_ && p[2] == "NOAUTH")
        {
            code_.clear(); ownerToken_.clear(); liveToken_.clear(); claimAttempts_ = 0; save_(code_, ownerToken_); nextSend_ = now;
        }
        else { error_ = "Connect code service: " + p[2]; active_ = false; }
    }
}

void PeerTraversal::tick(std::uint64_t now, bool connected)
{
    if (!active_) return;
    if (connected)
    {
        if (host_ && !suspended_ && !ownerToken_.empty() && !liveToken_.empty())
        {
            sendCommand("HOSTCLOSE|" + ownerToken_); liveToken_.clear(); suspended_ = true;
        }
        return;
    }
    if (host_)
    {
        if (suspended_) { suspended_ = false; nextSend_ = now; }
        if (now >= nextSend_)
        {
            if (ownerToken_.empty())
            {
                if (claimAttempts_ >= 4)
                {
                    error_ = "Could not get a connect code. Check your connection and try again."; active_ = false; return;
                }
                ++claimAttempts_;
                sendCommand("CLAIM|AUTO");
            }
            else if (liveToken_.empty()) sendCommand("HOSTOPEN|" + ownerToken_);
            else sendCommand("HOSTKEEP|" + ownerToken_);
            nextSend_ = now + (liveToken_.empty() ? 2000 : 10000);
        }
        if (!peerIp_.empty() && now < peerDeadline_ && now >= nextPunch_)
        {
            punch_(peerIp_, peerPort_, peerToken_); nextPunch_ = now + 1000;
        }
    }
    else if (now >= deadline_)
    {
        error_ = "Connection timed out. Check the connect code and try again."; active_ = false;
    }
    else if (peerIp_.empty() && now >= nextSend_)
    {
        sendCommand("JOIN|" + code_ + "|" + std::to_string(static_cast<std::uint32_t>(now)));
        nextSend_ = now + 3000;
    }
    else if (!peerIp_.empty() && now >= nextPunch_)
    {
        punch_(peerIp_, peerPort_, peerToken_); connect_(peerIp_, peerPort_); nextPunch_ = now + 1000;
    }
}

void PeerTraversal::close()
{
    if (active_ && host_ && !ownerToken_.empty() && !liveToken_.empty()) sendCommand("HOSTCLOSE|" + ownerToken_);
    host_ = active_ = suspended_ = false;
    code_.clear(); ownerToken_.clear(); liveToken_.clear(); peerIp_.clear(); peerToken_.clear(); error_.clear();
    peerPort_ = claimAttempts_ = 0; nextSend_ = deadline_ = nextPunch_ = peerDeadline_ = 0;
}
