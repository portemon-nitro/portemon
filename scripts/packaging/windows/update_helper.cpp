// Detached Windows full-package replacement helper.
//
// Runs outside the installed tree after the application quits: it waits for
// the exact parent process handle, validates the installed inventory and the
// staged sibling, swaps the directories on the same volume with rollback,
// relaunches the product executable, and publishes a terminal result marker.
// Only Win32 and C++17 are used; the CRT is linked statically (/MT) and no
// third-party ZIP, shell, or installer code is involved.

#ifndef UNICODE
#define UNICODE
#endif
#ifndef _UNICODE
#define _UNICODE
#endif

#include <windows.h>
#include <tlhelp32.h>

// The recovery dialog renders through MessageBoxW; declare the import
// explicitly so release and test link commands agree and never rely on an
// ambient library list from the host environment.
#pragma comment(lib, "User32.lib")

#include <cstdint>
#include <cstdio>
#include <cstring>
#include <string>
#include <vector>

namespace {

const wchar_t kMarkerHeader[] = L"PORTEMON-WINDOWS-UPDATE-1";
const wchar_t kManifestHeader[] = L"PORTEMON-INSTALL-1";
const wchar_t kManifestName[] = L"portemon-install.tsv";
const wchar_t kProductExe[] = L"Portemon Nitro.exe";
const wchar_t kHelperExe[] = L"portemon-update.exe";
const wchar_t kReadyName[] = L"windows-ready.tsv";
const wchar_t kApprovedName[] = L"windows-exit-approved.tsv";
const wchar_t kResultName[] = L"windows-result.tsv";
const wchar_t kJournalName[] = L"windows-journal.log";

const size_t kMaxFiles = 4096;
const uint64_t kMaxTotalBytes = uint64_t(1024) * 1024 * 1024;
const uint64_t kMaxManifestBytes = 1024 * 1024;
const DWORD kApprovalTimeoutMs = 60000;

struct Entry {
  std::wstring path;
  std::wstring lower;
  uint64_t size = 0;
  uint8_t sha[32] = {};
};

struct Options {
  std::wstring attempt;
  std::wstring root;
  std::wstring stage;
  std::wstring attemptDir;
  DWORD parentPid = 0;
  uint64_t parentCreated = 0;
  std::wstring currentVersion;
  std::wstring targetVersion;
  uint8_t stageManifestSha[32] = {};
};

void Fail(const std::wstring& message) {
  fwprintf(stderr, L"update_helper: %s\n", message.c_str());
}

std::wstring ToLower(std::wstring value) {
  for (wchar_t& c : value) {
    if (c >= L'A' && c <= L'Z') {
      c = wchar_t(c - L'A' + L'a');
    }
  }
  return value;
}

bool IsHex(const std::wstring& text) {
  if (text.size() != 64) {
    return false;
  }
  for (wchar_t c : text) {
    if (!((c >= L'0' && c <= L'9') || (c >= L'a' && c <= L'f'))) {
      return false;
    }
  }
  return true;
}

bool IsAttemptId(const std::wstring& text) {
  if (text.size() < 2 || text.size() > 64) {
    return false;
  }
  for (wchar_t c : text) {
    if (!((c >= L'0' && c <= L'9') || (c >= L'a' && c <= L'f'))) {
      return false;
    }
  }
  return true;
}

bool IsVersionText(const std::wstring& text) {
  if (text.empty() || text.size() > 128) {
    return false;
  }
  for (wchar_t c : text) {
    if (c <= 0x20 || c == 0x7F || c == L'\t' || c == L'\r' || c == L'\n' || c == L':') {
      return false;
    }
  }
  return true;
}

bool ParseU64(const wchar_t* text, uint64_t& out) {
  if (text == nullptr || *text == L'\0') {
    return false;
  }
  wchar_t* end = nullptr;
  unsigned long long value = wcstoull(text, &end, 10);
  if (end == nullptr || *end != L'\0') {
    return false;
  }
  out = value;
  return true;
}

bool ParseU32(const wchar_t* text, DWORD& out) {
  uint64_t value = 0;
  if (!ParseU64(text, value) || value > 0xFFFFFFFFULL) {
    return false;
  }
  out = DWORD(value);
  return true;
}

bool ParseHex32(const std::wstring& text, uint8_t out[32]) {
  if (!IsHex(text)) {
    return false;
  }
  for (size_t i = 0; i < 32; ++i) {
    wchar_t hi = text[2 * i];
    wchar_t lo = text[2 * i + 1];
    auto nibble = [](wchar_t c) -> unsigned {
      return unsigned(c <= L'9' ? c - L'0' : c - L'a' + 10);
    };
    out[i] = uint8_t((nibble(hi) << 4) | nibble(lo));
  }
  return true;
}

std::string ToUtf8(const std::wstring& text) {
  if (text.empty()) {
    return std::string();
  }
  int needed = WideCharToMultiByte(CP_UTF8, 0, text.c_str(), -1, nullptr, 0, nullptr, nullptr);
  if (needed <= 1) {
    return std::string();
  }
  std::string out(size_t(needed - 1), '\0');
  WideCharToMultiByte(CP_UTF8, 0, text.c_str(), -1, out.data(), needed, nullptr, nullptr);
  return out;
}

bool FromUtf8(const std::string& text, std::wstring& out) {
  if (text.empty()) {
    out.clear();
    return true;
  }
  int needed = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, text.c_str(), int(text.size()), nullptr, 0);
  if (needed <= 0) {
    return false;
  }
  out.resize(size_t(needed));
  return MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, text.c_str(), int(text.size()), out.data(), needed)
      == needed;
}

bool IsDosDeviceStem(const std::wstring& stem) {
  static const wchar_t* kDevices[] = {L"CON", L"PRN", L"AUX", L"NUL", nullptr};
  for (const wchar_t** device = kDevices; *device != nullptr; ++device) {
    if (_wcsicmp(stem.c_str(), *device) == 0) {
      return true;
    }
  }
  if ((stem.size() == 4 || stem.size() == 5)
      && (stem[0] == L'C' || stem[0] == L'c' || stem[0] == L'L' || stem[0] == L'l')) {
    wchar_t kind = stem[0] == L'C' || stem[0] == L'c' ? L'O' : L'P';
    if ((stem[1] == L'O' || stem[1] == L'o') && kind == L'O') {
      // COM1..COM9
    } else if (!((stem[1] == L'P' || stem[1] == L'p') && kind == L'P')) {
      return false;
    }
    if (stem[1] == L'O' || stem[1] == L'o') {
      if (!(stem[2] == L'M' || stem[2] == L'm')) {
        return false;
      }
    } else {
      if (!(stem[2] == L'T' || stem[2] == L't')) {
        return false;
      }
    }
    if (stem[3] < L'1' || stem[3] > L'9') {
      return false;
    }
    return stem.size() == 4;
  }
  return false;
}

bool CheckEntryPath(const std::wstring& path) {
  if (path.empty() || path.size() > 4096) {
    return false;
  }
  for (wchar_t c : path) {
    if (c < 0x20 || c == 0x7F || c == L'\\' || c == L':' || c == L'\t' || c == L'\r' || c == L'\n') {
      return false;
    }
  }
  if (path[0] == L'/') {
    return false;
  }
  size_t start = 0;
  while (true) {
    size_t slash = path.find(L'/', start);
    std::wstring part = slash == std::wstring::npos ? path.substr(start) : path.substr(start, slash - start);
    if (part.empty() || part == L"." || part == L"..") {
      return false;
    }
    if (part.back() == L' ' || part.back() == L'.') {
      return false;
    }
    size_t dot = part.find(L'.');
    std::wstring stem = dot == std::wstring::npos ? part : part.substr(0, dot);
    if (IsDosDeviceStem(stem)) {
      return false;
    }
    if (slash == std::wstring::npos) {
      break;
    }
    start = slash + 1;
  }
  return true;
}

// Minimal SHA-256 over bytes; used for manifest entries and marker digests.
class Sha256 {
 public:
  Sha256() { Reset(); }
  void Reset() {
    state_[0] = 0x6a09e667;
    state_[1] = 0xbb67ae85;
    state_[2] = 0x3c6ef372;
    state_[3] = 0xa54ff53a;
    state_[4] = 0x510e527f;
    state_[5] = 0x9b05688c;
    state_[6] = 0x1f83d9ab;
    state_[7] = 0x5be0cd19;
    length_ = 0;
    buffered_ = 0;
  }
  void Update(const uint8_t* data, size_t size) {
    length_ += uint64_t(size);
    while (size > 0) {
      size_t take = 64 - buffered_;
      if (take > size) {
        take = size;
      }
      memcpy(block_ + buffered_, data, take);
      buffered_ += take;
      data += take;
      size -= take;
      if (buffered_ == 64) {
        Compress();
        buffered_ = 0;
      }
    }
  }
  void Finish(uint8_t out[32]) {
    uint64_t bitLength = length_ * 8;
    uint8_t pad = 0x80;
    Update(&pad, 1);
    uint8_t zero = 0;
    while (buffered_ != 56) {
      Update(&zero, 1);
    }
    uint8_t trailer[8];
    for (int i = 0; i < 8; ++i) {
      trailer[i] = uint8_t(bitLength >> (56 - 8 * i));
    }
    Update(trailer, 8);
    for (int i = 0; i < 8; ++i) {
      out[4 * i] = uint8_t(state_[i] >> 24);
      out[4 * i + 1] = uint8_t(state_[i] >> 16);
      out[4 * i + 2] = uint8_t(state_[i] >> 8);
      out[4 * i + 3] = uint8_t(state_[i]);
    }
  }

 private:
  static uint32_t Rot(uint32_t value, unsigned bits) { return (value >> bits) | (value << (32 - bits)); }
  void Compress() {
    static const uint32_t kTable[64] = {
        0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
        0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
        0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
        0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
        0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
        0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
        0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
        0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2};
    uint32_t words[64];
    for (int i = 0; i < 16; ++i) {
      words[i] = (uint32_t(block_[4 * i]) << 24) | (uint32_t(block_[4 * i + 1]) << 16)
          | (uint32_t(block_[4 * i + 2]) << 8) | uint32_t(block_[4 * i + 3]);
    }
    for (int i = 16; i < 64; ++i) {
      uint32_t s0 = Rot(words[i - 15], 7) ^ Rot(words[i - 15], 18) ^ (words[i - 15] >> 3);
      uint32_t s1 = Rot(words[i - 2], 17) ^ Rot(words[i - 2], 19) ^ (words[i - 2] >> 10);
      words[i] = words[i - 16] + s0 + words[i - 7] + s1;
    }
    uint32_t a = state_[0], b = state_[1], c = state_[2], d = state_[3];
    uint32_t e = state_[4], f = state_[5], g = state_[6], h = state_[7];
    for (int i = 0; i < 64; ++i) {
      uint32_t s1 = Rot(e, 6) ^ Rot(e, 11) ^ Rot(e, 25);
      uint32_t ch = (e & f) ^ (~e & g);
      uint32_t t1 = h + s1 + ch + kTable[i] + words[i];
      uint32_t s0 = Rot(a, 2) ^ Rot(a, 13) ^ Rot(a, 22);
      uint32_t maj = (a & b) ^ (a & c) ^ (b & c);
      uint32_t t2 = s0 + maj;
      h = g;
      g = f;
      f = e;
      e = d + t1;
      d = c;
      c = b;
      b = a;
      a = t1 + t2;
    }
    state_[0] += a;
    state_[1] += b;
    state_[2] += c;
    state_[3] += d;
    state_[4] += e;
    state_[5] += f;
    state_[6] += g;
    state_[7] += h;
  }
  uint32_t state_[8];
  uint64_t length_;
  size_t buffered_;
  uint8_t block_[64];
};

std::wstring FullPath(const std::wstring& path) {
  DWORD needed = GetFullPathNameW(path.c_str(), 0, nullptr, nullptr);
  if (needed == 0 || needed > 32768) {
    return std::wstring();
  }
  std::wstring out(needed, L'\0');
  DWORD written = GetFullPathNameW(path.c_str(), needed, out.data(), nullptr);
  if (written == 0 || written >= needed) {
    return std::wstring();
  }
  out.resize(written);
  return out;
}

std::wstring CanonicalDir(std::wstring path) {
  while (path.size() > 1 && (path.back() == L'\\' || path.back() == L'/')) {
    path.pop_back();
  }
  return FullPath(path);
}

bool IsDriveRoot(const std::wstring& canonical) {
  return canonical.size() == 3 && canonical[1] == L':' && (canonical[2] == L'\\' || canonical[2] == L'/');
}

bool HasReparse(const std::wstring& path) {
  DWORD attributes = GetFileAttributesW(path.c_str());
  return attributes != INVALID_FILE_ATTRIBUTES && (attributes & FILE_ATTRIBUTE_REPARSE_POINT) != 0;
}

bool BelowDir(const std::wstring& dir, const std::wstring& path) {
  if (path.size() <= dir.size()) {
    return false;
  }
  if (_wcsnicmp(path.c_str(), dir.c_str(), dir.size()) != 0) {
    return false;
  }
  wchar_t next = path[dir.size()];
  return next == L'\\' || next == L'/';
}

bool ReadAllBytes(const std::wstring& path, std::vector<uint8_t>& out) {
  HANDLE handle = CreateFileW(path.c_str(), GENERIC_READ, FILE_SHARE_READ, nullptr, OPEN_EXISTING,
      FILE_ATTRIBUTE_NORMAL, nullptr);
  if (handle == INVALID_HANDLE_VALUE) {
    return false;
  }
  out.clear();
  uint8_t chunk[65536];
  bool ok = true;
  while (true) {
    DWORD got = 0;
    if (!ReadFile(handle, chunk, sizeof(chunk), &got, nullptr)) {
      ok = false;
      break;
    }
    if (got == 0) {
      break;
    }
    out.insert(out.end(), chunk, chunk + got);
  }
  CloseHandle(handle);
  return ok;
}

bool HashFile(const std::wstring& path, uint64_t& size, uint8_t sha[32]) {
  HANDLE handle = CreateFileW(path.c_str(), GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_DELETE, nullptr,
      OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL | FILE_FLAG_SEQUENTIAL_SCAN, nullptr);
  if (handle == INVALID_HANDLE_VALUE) {
    return false;
  }
  LARGE_INTEGER fileSize;
  if (!GetFileSizeEx(handle, &fileSize) || fileSize.QuadPart < 0) {
    CloseHandle(handle);
    return false;
  }
  Sha256 hasher;
  uint8_t chunk[65536];
  bool ok = true;
  uint64_t total = 0;
  while (true) {
    DWORD got = 0;
    if (!ReadFile(handle, chunk, sizeof(chunk), &got, nullptr)) {
      ok = false;
      break;
    }
    if (got == 0) {
      break;
    }
    hasher.Update(chunk, got);
    total += got;
  }
  if (total != uint64_t(fileSize.QuadPart)) {
    ok = false;
  }
  CloseHandle(handle);
  if (!ok) {
    return false;
  }
  size = total;
  hasher.Finish(sha);
  return true;
}

std::vector<std::wstring> SplitLines(const std::string& text) {
  std::vector<std::wstring> lines;
  size_t start = 0;
  while (true) {
    size_t end = text.find('\n', start);
    std::string part = end == std::string::npos ? text.substr(start) : text.substr(start, end - start);
    std::wstring wide;
    if (!FromUtf8(part, wide)) {
      return {};
    }
    lines.push_back(wide);
    if (end == std::string::npos) {
      break;
    }
    start = end + 1;
  }
  return lines;
}

bool ParseManifest(const std::vector<uint8_t>& raw, const std::wstring& version, std::vector<Entry>& entries) {
  entries.clear();
  if (raw.size() > kMaxManifestBytes || raw.empty() || raw.back() != '\n') {
    return false;
  }
  std::string text(reinterpret_cast<const char*>(raw.data()), raw.size());
  if (text.find('\r') != std::string::npos) {
    return false;
  }
  std::vector<std::wstring> lines = SplitLines(text);
  if (lines.size() < 3 || !lines.back().empty() || lines[lines.size() - 2].empty()) {
    return false;
  }
  lines.pop_back();
  if (lines[0] != kManifestHeader) {
    return false;
  }
  size_t tab = lines[1].find(L'\t');
  if (tab == std::wstring::npos || lines[1].find(L'\t', tab + 1) != std::wstring::npos) {
    return false;
  }
  if (lines[1].substr(0, tab) != L"version" || lines[1].substr(tab + 1) != version) {
    return false;
  }
  uint64_t total = 0;
  std::wstring previous;
  bool first = true;
  for (size_t i = 2; i < lines.size(); ++i) {
    const std::wstring& line = lines[i];
    size_t first_tab = line.find(L'\t');
    size_t second_tab = first_tab == std::wstring::npos ? std::wstring::npos : line.find(L'\t', first_tab + 1);
    size_t third_tab = second_tab == std::wstring::npos ? std::wstring::npos : line.find(L'\t', second_tab + 1);
    if (first_tab == std::wstring::npos || second_tab == std::wstring::npos || third_tab == std::wstring::npos
        || line.find(L'\t', third_tab + 1) != std::wstring::npos) {
      return false;
    }
    if (line.substr(0, first_tab) != L"file") {
      return false;
    }
    std::wstring sizeText = line.substr(first_tab + 1, second_tab - first_tab - 1);
    std::wstring shaText = line.substr(second_tab + 1, third_tab - second_tab - 1);
    std::wstring path = line.substr(third_tab + 1);
    if (sizeText.empty() || sizeText.size() > 12) {
      return false;
    }
    for (wchar_t c : sizeText) {
      if (c < L'0' || c > L'9') {
        return false;
      }
    }
    if (sizeText.size() > 1 && sizeText[0] == L'0') {
      return false;
    }
    uint64_t size = 0;
    if (!ParseU64(sizeText.c_str(), size) || size > kMaxTotalBytes) {
      return false;
    }
    uint8_t sha[32];
    if (!ParseHex32(shaText, sha)) {
      return false;
    }
    if (!CheckEntryPath(path)) {
      return false;
    }
    std::wstring lower = ToLower(path);
    if (!first && lower <= previous) {
      return false;
    }
    first = false;
    previous = lower;
    Entry entry;
    entry.path = path;
    entry.lower = lower;
    entry.size = size;
    memcpy(entry.sha, sha, 32);
    entries.push_back(entry);
    total += size;
  }
  if (entries.size() > kMaxFiles || total > kMaxTotalBytes) {
    return false;
  }
  bool hasProduct = false;
  bool hasHelper = false;
  for (const Entry& entry : entries) {
    if (entry.lower == ToLower(kProductExe)) {
      hasProduct = true;
    }
    if (entry.lower == ToLower(kHelperExe)) {
      hasHelper = true;
    }
    size_t dot = entry.lower.rfind(L'.');
    if (dot != std::wstring::npos && entry.lower.substr(dot) == L".exe") {
      if (entry.lower != ToLower(kProductExe) && entry.lower != ToLower(kHelperExe)) {
        return false;
      }
    }
  }
  return hasProduct && hasHelper;
}

bool CollectTree(const std::wstring& root, std::vector<Entry>& files, std::vector<std::wstring>& dirs) {
  files.clear();
  dirs.clear();
  std::vector<std::wstring> stack;
  stack.push_back(root);
  while (!stack.empty()) {
    std::wstring dir = stack.back();
    stack.pop_back();
    std::wstring pattern = dir + L"\\*";
    WIN32_FIND_DATAW found;
    HANDLE handle = FindFirstFileW(pattern.c_str(), &found);
    if (handle == INVALID_HANDLE_VALUE) {
      return false;
    }
    do {
      std::wstring name = found.cFileName;
      if (name == L"." || name == L"..") {
        continue;
      }
      std::wstring full = dir + L"\\" + name;
      bool isDir = (found.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) != 0;
      bool isReparse = (found.dwFileAttributes & FILE_ATTRIBUTE_REPARSE_POINT) != 0;
      if (isReparse || HasReparse(full)) {
        FindClose(handle);
        return false;
      }
      if (isDir) {
        dirs.push_back(full);
        stack.push_back(full);
      } else {
        Entry entry;
        entry.path = full;
        files.push_back(entry);
      }
    } while (FindNextFileW(handle, &found));
    DWORD error = GetLastError();
    FindClose(handle);
    if (error != ERROR_NO_MORE_FILES) {
      return false;
    }
  }
  return true;
}

bool ValidateTree(const std::wstring& root, const std::vector<Entry>& manifest) {
  std::vector<Entry> files;
  std::vector<std::wstring> dirs;
  if (!CollectTree(root, files, dirs)) {
    return false;
  }
  // The inventory lives beside the tree but is never a listed entry.
  std::wstring manifestPath = root + L"\\" + kManifestName;
  std::vector<Entry> payload;
  for (const Entry& file : files) {
    if (_wcsicmp(file.path.c_str(), manifestPath.c_str()) != 0) {
      payload.push_back(file);
    }
  }
  if (payload.size() != manifest.size()) {
    return false;
  }
  for (const std::wstring& dir : dirs) {
    bool implied = false;
    for (const Entry& entry : manifest) {
      std::wstring want = root + L"\\";
      std::wstring probe = entry.path;
      for (wchar_t& c : probe) {
        if (c == L'/') {
          c = L'\\';
        }
      }
      want += probe;
      size_t slash = want.rfind(L'\\');
      std::wstring parent = slash == std::wstring::npos ? L"" : want.substr(0, slash);
      while (!parent.empty()) {
        if (_wcsicmp(parent.c_str(), dir.c_str()) == 0) {
          implied = true;
          break;
        }
        size_t inner = parent.rfind(L'\\');
        if (inner == std::wstring::npos) {
          break;
        }
        parent = parent.substr(0, inner);
      }
      if (implied) {
        break;
      }
    }
    if (!implied) {
      return false;
    }
  }
  for (const Entry& want : manifest) {
    std::wstring native = want.path;
    for (wchar_t& c : native) {
      if (c == L'/') {
        c = L'\\';
      }
    }
    std::wstring full = root + L"\\" + native;
    uint64_t size = 0;
    uint8_t sha[32];
    if (!HashFile(full, size, sha)) {
      return false;
    }
    if (size != want.size || memcmp(sha, want.sha, 32) != 0) {
      return false;
    }
  }
  return true;
}

bool WriteFileAtomic(const std::wstring& dir, const std::wstring& name, const std::string& bytes) {
  std::wstring tmp = dir + L"\\" + name + L".tmp";
  std::wstring final = dir + L"\\" + name;
  HANDLE handle = CreateFileW(tmp.c_str(), GENERIC_WRITE, 0, nullptr, CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (handle == INVALID_HANDLE_VALUE) {
    return false;
  }
  DWORD written = 0;
  bool ok = true;
  size_t offset = 0;
  while (offset < bytes.size()) {
    DWORD take = bytes.size() - offset > 65536 ? 65536 : DWORD(bytes.size() - offset);
    if (!WriteFile(handle, bytes.data() + offset, take, &written, nullptr) || written != take) {
      ok = false;
      break;
    }
    offset += written;
  }
  if (ok) {
    ok = FlushFileBuffers(handle) != FALSE;
  }
  CloseHandle(handle);
  if (!ok) {
    DeleteFileW(tmp.c_str());
    return false;
  }
  if (!MoveFileExW(tmp.c_str(), final.c_str(), MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH)) {
    DeleteFileW(tmp.c_str());
    return false;
  }
  return true;
}

bool WriteMarker(const std::wstring& dir, const std::wstring& name, const std::vector<std::wstring>& fields) {
  std::string bytes = ToUtf8(kMarkerHeader) + "\n";
  for (const std::wstring& field : fields) {
    for (wchar_t c : field) {
      if (c == L'\t' || c == L'\r' || c == L'\n') {
        return false;
      }
    }
    bytes += ToUtf8(field) + "\n";
  }
  return WriteFileAtomic(dir, name, bytes);
}

void AppendJournal(const std::wstring& dir, const std::string& line) {
  std::wstring path = dir + L"\\" + kJournalName;
  HANDLE handle = CreateFileW(path.c_str(), FILE_APPEND_DATA, FILE_SHARE_READ, nullptr, OPEN_ALWAYS,
      FILE_ATTRIBUTE_NORMAL, nullptr);
  if (handle == INVALID_HANDLE_VALUE) {
    return;
  }
  DWORD written = 0;
  WriteFile(handle, line.c_str(), DWORD(line.size()), &written, nullptr);
  FlushFileBuffers(handle);
  CloseHandle(handle);
}

std::string ReadMarkerValue(const std::wstring& dir, const std::wstring& name, const std::wstring& key) {
  std::vector<uint8_t> raw;
  if (!ReadAllBytes(dir + L"\\" + name, raw) || raw.empty()) {
    return std::string();
  }
  std::string text(reinterpret_cast<const char*>(raw.data()), raw.size());
  if (text.find('\r') != std::string::npos) {
    return std::string();
  }
  std::vector<std::wstring> lines = SplitLines(text);
  if (lines.size() < 2 || !lines.back().empty() || lines[0] != kMarkerHeader) {
    return std::string();
  }
  std::string want = ToUtf8(key) + "\t";
  for (size_t i = 1; i + 1 < lines.size(); ++i) {
    std::string line = ToUtf8(lines[i]);
    if (line.compare(0, want.size(), want) == 0 && line.find('\t', want.size()) == std::string::npos) {
      return line.substr(want.size());
    }
  }
  return std::string();
}

uint64_t Fn1a64(const std::wstring& text) {
  uint64_t hash = 1469598103934665603ULL;
  for (wchar_t c : ToLower(text)) {
    hash ^= uint64_t(c);
    hash *= 1099511628211ULL;
  }
  return hash;
}

bool CopyStageToSibling(const std::wstring& stage, const std::wstring& sibling,
    const std::vector<Entry>& manifest, const std::wstring& version) {
  if (!CreateDirectoryW(sibling.c_str(), nullptr)) {
    return false;
  }
  for (const Entry& entry : manifest) {
    std::wstring native = entry.path;
    for (wchar_t& c : native) {
      if (c == L'/') {
        c = L'\\';
      }
    }
    std::wstring source = stage + L"\\" + native;
    std::wstring target = sibling + L"\\" + native;
    size_t slash = native.rfind(L'\\');
    if (slash != std::wstring::npos) {
      std::wstring targetDir = sibling + L"\\" + native.substr(0, slash);
      std::wstring build;
      for (size_t i = 0; i < targetDir.size(); ++i) {
        build.push_back(targetDir[i]);
        if (targetDir[i] == L'\\' && i > 2) {
          CreateDirectoryW(build.c_str(), nullptr);
        }
      }
      CreateDirectoryW(targetDir.c_str(), nullptr);
    }
    HANDLE in = CreateFileW(source.c_str(), GENERIC_READ, FILE_SHARE_READ, nullptr, OPEN_EXISTING,
        FILE_ATTRIBUTE_NORMAL | FILE_FLAG_SEQUENTIAL_SCAN, nullptr);
    if (in == INVALID_HANDLE_VALUE) {
      return false;
    }
    HANDLE out = CreateFileW(target.c_str(), GENERIC_WRITE, 0, nullptr, CREATE_NEW, FILE_ATTRIBUTE_NORMAL, nullptr);
    if (out == INVALID_HANDLE_VALUE) {
      CloseHandle(in);
      return false;
    }
    Sha256 hasher;
    uint8_t chunk[65536];
    DWORD put = 0;
    bool ok = true;
    uint64_t total = 0;
    while (true) {
      DWORD got = 0;
      if (!ReadFile(in, chunk, sizeof(chunk), &got, nullptr)) {
        ok = false;
        break;
      }
      if (got == 0) {
        break;
      }
      hasher.Update(chunk, got);
      total += got;
      if (!WriteFile(out, chunk, got, &put, nullptr) || put != got) {
        ok = false;
        break;
      }
    }
    if (total != entry.size) {
      ok = false;
    }
    uint8_t sha[32];
    hasher.Finish(sha);
    if (memcmp(sha, entry.sha, 32) != 0) {
      ok = false;
    }
    if (ok) {
      ok = FlushFileBuffers(out) != FALSE;
    }
    CloseHandle(in);
    CloseHandle(out);
    if (!ok) {
      DeleteFileW(target.c_str());
      return false;
    }
  }
  std::wstring manifestSource = stage + L"\\" + kManifestName;
  std::wstring manifestTarget = sibling + L"\\" + kManifestName;
  std::vector<uint8_t> raw;
  if (!ReadAllBytes(manifestSource, raw)) {
    return false;
  }
  std::vector<Entry> parsed;
  if (!ParseManifest(raw, version, parsed) || parsed.size() != manifest.size()) {
    return false;
  }
  HANDLE in = CreateFileW(manifestSource.c_str(), GENERIC_READ, FILE_SHARE_READ, nullptr, OPEN_EXISTING,
      FILE_ATTRIBUTE_NORMAL, nullptr);
  HANDLE out = CreateFileW(manifestTarget.c_str(), GENERIC_WRITE, 0, nullptr, CREATE_NEW, FILE_ATTRIBUTE_NORMAL,
      nullptr);
  if (in == INVALID_HANDLE_VALUE || out == INVALID_HANDLE_VALUE) {
    if (in != INVALID_HANDLE_VALUE) {
      CloseHandle(in);
    }
    if (out != INVALID_HANDLE_VALUE) {
      CloseHandle(out);
    }
    return false;
  }
  uint8_t chunk[65536];
  DWORD put = 0;
  bool ok = true;
  while (true) {
    DWORD got = 0;
    if (!ReadFile(in, chunk, sizeof(chunk), &got, nullptr)) {
      ok = false;
      break;
    }
    if (got == 0) {
      break;
    }
    if (!WriteFile(out, chunk, got, &put, nullptr) || put != got) {
      ok = false;
      break;
    }
  }
  if (ok) {
    ok = FlushFileBuffers(out) != FALSE;
  }
  CloseHandle(in);
  CloseHandle(out);
  if (!ok) {
    DeleteFileW(manifestTarget.c_str());
    return false;
  }
  return true;
}

bool RemoveTree(const std::wstring& root) {
  std::vector<std::wstring> files;
  std::vector<std::wstring> dirs;
  if (!CollectTree(root, files, dirs)) {
    return false;
  }
  for (const Entry& file : files) {
    if (!DeleteFileW(file.path.c_str())) {
      return false;
    }
  }
  for (auto it = dirs.rbegin(); it != dirs.rend(); ++it) {
    if (!RemoveDirectoryW(it->c_str())) {
      return false;
    }
  }
  return RemoveDirectoryW(root.c_str()) != FALSE;
}

bool SameExecutableRunning(const std::wstring& exePath, DWORD selfPid) {
  HANDLE snapshot = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
  if (snapshot == INVALID_HANDLE_VALUE) {
    return true;
  }
  PROCESSENTRY32W entry;
  entry.dwSize = sizeof(entry);
  bool found = false;
  if (Process32FirstW(snapshot, &entry)) {
    do {
      if (entry.th32ProcessID == selfPid || entry.th32ProcessID == 0) {
        continue;
      }
      HANDLE process = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, entry.th32ProcessID);
      if (process == nullptr) {
        continue;
      }
      wchar_t image[MAX_PATH * 4];
      DWORD size = DWORD(sizeof(image) / sizeof(image[0]));
      bool match = QueryFullProcessImageNameW(process, 0, image, &size) && _wcsicmp(image, exePath.c_str()) == 0;
      CloseHandle(process);
      if (match) {
        found = true;
        break;
      }
    } while (Process32NextW(snapshot, &entry));
  }
  CloseHandle(snapshot);
  return found;
}

bool WriteResult(const Options& options, const std::wstring& phase, const std::wstring& previous,
    const std::wstring& sibling, const std::string& detail) {
  std::vector<std::wstring> fields;
  fields.push_back(L"kind\tresult");
  fields.push_back(std::wstring(L"attempt\t") + options.attempt);
  fields.push_back(std::wstring(L"phase\t") + phase);
  fields.push_back(std::wstring(L"expected\t") + options.targetVersion);
  fields.push_back(std::wstring(L"root\t") + options.root);
  fields.push_back(std::wstring(L"previous\t") + previous);
  fields.push_back(std::wstring(L"stage\t") + sibling);
  std::wstring wideDetail;
  if (!FromUtf8(detail, wideDetail)) {
    wideDetail = L"the replacement did not finish";
  }
  for (wchar_t& c : wideDetail) {
    if (c == L'\t' || c == L'\r' || c == L'\n') {
      c = L' ';
    }
  }
  fields.push_back(std::wstring(L"detail\t") + wideDetail);
  return WriteMarker(options.attemptDir, kResultName, fields);
}

void ShowRecovery(const std::wstring& title, const std::string& detail) {
  std::wstring wide;
  if (!FromUtf8(detail, wide)) {
    wide = L"the replacement did not finish; the previous installation was kept";
  }
  MessageBoxW(nullptr, wide.c_str(), title.c_str(), MB_OK | MB_ICONERROR | MB_SETFOREGROUND);
}

bool ParseArgs(int argc, wchar_t** argv, Options& options) {
  std::vector<std::pair<std::wstring, std::wstring>> seen;
  for (int i = 1; i < argc; ++i) {
    std::wstring flag = argv[i];
    if (i + 1 >= argc) {
      Fail(L"missing value for flag");
      return false;
    }
    seen.push_back({flag, argv[++i]});
  }
  auto take = [&](const wchar_t* flag, std::wstring& out) -> bool {
    bool found = false;
    for (const auto& item : seen) {
      if (item.first == flag) {
        if (found) {
          Fail(L"duplicate flag");
          return false;
        }
        found = true;
        out = item.second;
      }
    }
    if (!found) {
      Fail(L"missing flag");
      return false;
    }
    return true;
  };
  std::wstring attempt, root, stage, attemptDir, parentPid, parentCreated, currentVersion, targetVersion,
      stageManifestSha;
  if (!take(L"--attempt", attempt) || !take(L"--root", root) || !take(L"--stage", stage)
      || !take(L"--attempt-dir", attemptDir) || !take(L"--parent-pid", parentPid)
      || !take(L"--parent-created", parentCreated) || !take(L"--current-version", currentVersion)
      || !take(L"--target-version", targetVersion) || !take(L"--stage-manifest-sha256", stageManifestSha)) {
    return false;
  }
  for (const auto& item : seen) {
    if (item.first != L"--attempt" && item.first != L"--root" && item.first != L"--stage"
        && item.first != L"--attempt-dir" && item.first != L"--parent-pid" && item.first != L"--parent-created"
        && item.first != L"--current-version" && item.first != L"--target-version"
        && item.first != L"--stage-manifest-sha256") {
      Fail(L"unknown flag");
      return false;
    }
  }
  if (!IsAttemptId(attempt) || !IsVersionText(currentVersion) || !IsVersionText(targetVersion)) {
    Fail(L"malformed identity argument");
    return false;
  }
  if (!ParseU32(parentPid.c_str(), options.parentPid) || options.parentPid == 0) {
    Fail(L"malformed parent process identity");
    return false;
  }
  if (!ParseU64(parentCreated.c_str(), options.parentCreated) || options.parentCreated == 0) {
    Fail(L"malformed parent creation time");
    return false;
  }
  if (!ParseHex32(stageManifestSha, options.stageManifestSha)) {
    Fail(L"malformed stage manifest digest");
    return false;
  }
  options.attempt = attempt;
  options.root = CanonicalDir(root);
  options.stage = CanonicalDir(stage);
  options.attemptDir = CanonicalDir(attemptDir);
  options.currentVersion = currentVersion;
  options.targetVersion = targetVersion;
  if (options.root.empty() || options.stage.empty() || options.attemptDir.empty()) {
    Fail(L"unresolvable directory argument");
    return false;
  }
  if (IsDriveRoot(options.root) || HasReparse(options.root)) {
    Fail(L"install root is not a plain directory");
    return false;
  }
  if (options.stage == options.root || BelowDir(options.root, options.stage)
      || BelowDir(options.stage, options.root)) {
    Fail(L"stage overlaps the install root");
    return false;
  }
  if (options.attemptDir == options.root || BelowDir(options.root, options.attemptDir)) {
    Fail(L"attempt directory overlaps the install root");
    return false;
  }
  DWORD attributes = GetFileAttributesW(options.attemptDir.c_str());
  if (attributes == INVALID_FILE_ATTRIBUTES || (attributes & FILE_ATTRIBUTE_DIRECTORY) == 0) {
    Fail(L"attempt directory is missing");
    return false;
  }
  attributes = GetFileAttributesW(options.stage.c_str());
  if (attributes == INVALID_FILE_ATTRIBUTES || (attributes & FILE_ATTRIBUTE_DIRECTORY) == 0) {
    Fail(L"stage directory is missing");
    return false;
  }
  return true;
}

bool LoadStagedManifest(const Options& options, std::vector<Entry>& entries) {
  std::vector<uint8_t> raw;
  if (!ReadAllBytes(options.stage + L"\\" + kManifestName, raw)) {
    Fail(L"staged inventory is unreadable");
    return false;
  }
  Sha256 hasher;
  hasher.Update(raw.data(), raw.size());
  uint8_t sha[32];
  hasher.Finish(sha);
  if (memcmp(sha, options.stageManifestSha, 32) != 0) {
    Fail(L"staged inventory digest differs");
    return false;
  }
  std::vector<Entry> parsed;
  if (!ParseManifest(raw, options.targetVersion, parsed)) {
    Fail(L"staged inventory is invalid");
    return false;
  }
  entries = parsed;
  if (!ValidateTree(options.stage, entries)) {
    Fail(L"staged tree does not match its inventory");
    return false;
  }
  return true;
}

bool LoadInstalledManifest(const Options& options, std::vector<Entry>& entries) {
  std::vector<uint8_t> raw;
  if (!ReadAllBytes(options.root + L"\\" + kManifestName, raw)) {
    Fail(L"installed inventory is unreadable");
    return false;
  }
  std::vector<Entry> parsed;
  if (!ParseManifest(raw, options.currentVersion, parsed)) {
    Fail(L"installed inventory is invalid");
    return false;
  }
  entries = parsed;
  if (!ValidateTree(options.root, entries)) {
    Fail(L"installed tree does not match its inventory");
    return false;
  }
  return true;
}

}  // namespace

int wmain(int argc, wchar_t** argv) {
  Options options;
  if (!ParseArgs(argc, argv, options)) {
    return 1;
  }

  wchar_t ownPath[MAX_PATH * 4];
  DWORD ownSize = GetModuleFileNameW(nullptr, ownPath, DWORD(sizeof(ownPath) / sizeof(ownPath[0])));
  if (ownSize == 0) {
    Fail(L"helper image path is unavailable");
    return 1;
  }
  std::wstring own = FullPath(ownPath);
  if (own.empty() || own == options.root || BelowDir(options.root, own)) {
    Fail(L"helper runs inside the install root");
    return 1;
  }

  std::wstring installedExe = options.root + L"\\" + kProductExe;
  DWORD exeAttributes = GetFileAttributesW(installedExe.c_str());
  if (exeAttributes == INVALID_FILE_ATTRIBUTES || (exeAttributes & FILE_ATTRIBUTE_DIRECTORY) != 0) {
    Fail(L"installed executable is missing");
    return 1;
  }

  std::vector<Entry> installed;
  if (!LoadInstalledManifest(options, installed)) {
    return 1;
  }
  std::vector<Entry> staged;
  if (!LoadStagedManifest(options, staged)) {
    return 1;
  }

  HANDLE parent = OpenProcess(SYNCHRONIZE | PROCESS_QUERY_LIMITED_INFORMATION, FALSE, options.parentPid);
  if (parent == nullptr) {
    Fail(L"parent process handle is unavailable");
    return 1;
  }
  wchar_t parentImage[MAX_PATH * 4];
  DWORD parentImageSize = DWORD(sizeof(parentImage) / sizeof(parentImage[0]));
  bool parentMatches = QueryFullProcessImageNameW(parent, 0, parentImage, &parentImageSize) != FALSE
      && _wcsicmp(FullPath(parentImage).c_str(), FullPath(installedExe).c_str()) == 0;
  FILETIME created = {};
  FILETIME exited = {};
  FILETIME kernel = {};
  FILETIME user = {};
  bool timeMatches = false;
  if (parentMatches && GetProcessTimes(parent, &created, &exited, &kernel, &user)) {
    uint64_t stamp = (uint64_t(created.dwHighDateTime) << 32) | created.dwLowDateTime;
    timeMatches = stamp == options.parentCreated;
  }
  if (!parentMatches || !timeMatches) {
    Fail(L"parent process identity differs");
    CloseHandle(parent);
    return 1;
  }

  std::wstring mutexName = L"Local\\PortemonUpdate_";
  wchar_t hex[17];
  uint64_t rootHash = Fn1a64(options.root);
  for (int i = 0; i < 16; ++i) {
    unsigned nibble = unsigned((rootHash >> (60 - 4 * i)) & 0xF);
    hex[i] = wchar_t(nibble < 10 ? L'0' + nibble : L'a' + nibble - 10);
  }
  hex[16] = L'\0';
  mutexName += hex;
  HANDLE mutex = CreateMutexW(nullptr, FALSE, mutexName.c_str());
  if (mutex == nullptr || GetLastError() == ERROR_ALREADY_EXISTS) {
    Fail(L"another replacement owns this install root");
    if (mutex != nullptr) {
      CloseHandle(mutex);
    }
    CloseHandle(parent);
    return 1;
  }

  ULARGE_INTEGER freeBytes = {};
  ULARGE_INTEGER totalBytes = {};
  uint64_t stageBytes = 0;
  for (const Entry& entry : staged) {
    stageBytes += entry.size;
  }
  if (!GetDiskFreeSpaceExW(options.root.c_str(), &freeBytes, &totalBytes, nullptr)
      || freeBytes.QuadPart < stageBytes + (64ULL * 1024 * 1024)) {
    Fail(L"insufficient disk space for the sibling stage");
    CloseHandle(mutex);
    CloseHandle(parent);
    return 1;
  }

  size_t slash = options.root.find_last_of(L"\\/");
  std::wstring parentDir = slash == std::wstring::npos ? L"." : options.root.substr(0, slash);
  std::wstring base = slash == std::wstring::npos ? options.root : options.root.substr(slash + 1);
  std::wstring sibling = parentDir + L"\\" + base + L".portemon-stage-" + options.attempt;
  std::wstring previous = parentDir + L"\\" + base + L".portemon-previous-" + options.attempt;
  if (GetFileAttributesW(sibling.c_str()) != INVALID_FILE_ATTRIBUTES
      || GetFileAttributesW(previous.c_str()) != INVALID_FILE_ATTRIBUTES) {
    Fail(L"a previous transaction still owns its directories");
    CloseHandle(mutex);
    CloseHandle(parent);
    return 1;
  }

  if (!CopyStageToSibling(options.stage, sibling, staged, options.targetVersion)) {
    Fail(L"sibling stage copy failed verification");
    RemoveTree(sibling);
    CloseHandle(mutex);
    CloseHandle(parent);
    return 1;
  }

  std::vector<std::wstring> readyFields;
  readyFields.push_back(L"kind\tready");
  readyFields.push_back(std::wstring(L"attempt\t") + options.attempt);
  readyFields.push_back(std::wstring(L"root\t") + options.root);
  readyFields.push_back(std::wstring(L"stage\t") + sibling);
  readyFields.push_back(std::wstring(L"version\t") + options.targetVersion);
  if (!WriteMarker(options.attemptDir, kReadyName, readyFields)) {
    Fail(L"ready marker is unwritable");
    RemoveTree(sibling);
    CloseHandle(mutex);
    CloseHandle(parent);
    return 1;
  }

  DWORD waited = 0;
  bool approved = false;
  bool exited = false;
  while (waited < kApprovalTimeoutMs) {
    DWORD step = 250;
    DWORD status = WaitForSingleObject(parent, step);
    waited += step;
    if (status == WAIT_OBJECT_0) {
      exited = true;
    }
    std::string approval = ReadMarkerValue(options.attemptDir, kApprovedName, L"attempt");
    if (!approval.empty() && approval == ToUtf8(options.attempt)) {
      approved = true;
    }
    if (approved && exited) {
      break;
    }
    if (exited && !approved) {
      break;
    }
  }
  if (!approved || !exited) {
    std::string detail = "the application did not approve a clean exit in time; nothing was replaced";
    if (exited && !approved) {
      detail = "the application exited without its clean-exit approval; nothing was replaced";
    }
    WriteResult(options, L"aborted", L"", sibling, detail);
    RemoveTree(sibling);
    CloseHandle(mutex);
    CloseHandle(parent);
    return 2;
  }

  DWORD selfPid = GetCurrentProcessId();
  if (SameExecutableRunning(installedExe, selfPid)) {
    std::string detail = "another process still runs the installed executable; nothing was replaced";
    WriteResult(options, L"aborted", L"", sibling, detail);
    RemoveTree(sibling);
    CloseHandle(mutex);
    CloseHandle(parent);
    return 2;
  }

  std::vector<Entry> recheck;
  if (!LoadInstalledManifest(options, recheck)) {
    std::string detail = "the installed tree changed while waiting; nothing was replaced";
    WriteResult(options, L"aborted", L"", sibling, detail);
    RemoveTree(sibling);
    CloseHandle(mutex);
    CloseHandle(parent);
    return 2;
  }

  std::string journal = "swap root=" + ToUtf8(options.root) + " previous=" + ToUtf8(previous) + " stage="
      + ToUtf8(sibling) + "\n";
  AppendJournal(options.attemptDir, journal);
  if (!MoveFileW(options.root.c_str(), previous.c_str())) {
    std::string detail = "the installed directory could not be parked; nothing was replaced";
    WriteResult(options, L"aborted", previous, sibling, detail);
    ShowRecovery(L"Port\u00E9mon Nitro update", detail);
    CloseHandle(mutex);
    CloseHandle(parent);
    return 3;
  }
  AppendJournal(options.attemptDir, "parked original\n");
  if (!MoveFileW(sibling.c_str(), options.root.c_str())) {
    DWORD moveError = GetLastError();
    AppendJournal(options.attemptDir, "promotion failed, restoring original\n");
    if (MoveFileW(previous.c_str(), options.root.c_str())) {
      std::string detail = "the replacement could not be promoted; the previous installation was restored";
      WriteResult(options, L"restored", previous, sibling, detail);
      ShowRecovery(L"Port\u00E9mon Nitro update", detail);
      CloseHandle(mutex);
      CloseHandle(parent);
      return 3;
    }
    char narrow[64];
    snprintf(narrow, sizeof(narrow), "code %lu", ULONG(moveError));
    std::string detail = std::string("the replacement stalled between directories (") + narrow
        + "); the previous installation was kept at " + ToUtf8(previous)
        + " and can be renamed back to the original folder";
    WriteResult(options, L"recovery_required", previous, sibling, detail);
    ShowRecovery(L"Port\u00E9mon Nitro update", detail);
    CloseHandle(mutex);
    CloseHandle(parent);
    return 3;
  }
  AppendJournal(options.attemptDir, "promoted sibling\n");

  std::wstring newExe = options.root + L"\\" + kProductExe;
  std::wstring command = L"\"" + newExe + L"\"";
  STARTUPINFOW startup = {};
  startup.cb = sizeof(startup);
  PROCESS_INFORMATION child = {};
  std::wstring workDir = options.root;
  std::vector<wchar_t> mutableCommand(command.begin(), command.end());
  mutableCommand.push_back(L'\0');
  if (!CreateProcessW(newExe.c_str(), mutableCommand.data(), nullptr, nullptr, FALSE,
          CREATE_NO_WINDOW | DETACHED_PROCESS, nullptr, workDir.c_str(), &startup, &child)) {
    AppendJournal(options.attemptDir, "relaunch failed, restoring original\n");
    if (MoveFileW(options.root.c_str(), sibling.c_str()) && MoveFileW(previous.c_str(), options.root.c_str())) {
      std::string detail = "the new application would not start; the previous installation was restored";
      WriteResult(options, L"restored", previous, sibling, detail);
      ShowRecovery(L"Port\u00E9mon Nitro update", detail);
      CloseHandle(mutex);
      CloseHandle(parent);
      return 3;
    }
    std::string detail = std::string("the new application would not start; the previous installation was kept at ")
        + ToUtf8(previous) + " and can be renamed back to the original folder";
    WriteResult(options, L"recovery_required", previous, sibling, detail);
    ShowRecovery(L"Port\u00E9mon Nitro update", detail);
    CloseHandle(mutex);
    CloseHandle(parent);
    return 3;
  }
  CloseHandle(child.hThread);
  CloseHandle(child.hProcess);

  std::string detail = "the replacement was installed and relaunched";
  WriteResult(options, L"relaunched", previous, sibling, detail);
  CloseHandle(mutex);
  CloseHandle(parent);
  return 0;
}
