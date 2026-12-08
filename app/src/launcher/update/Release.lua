-- Pure GitHub release candidate selection over synthetic release rows.
-- No network, no UI: normalizes the release list, compares versions with
-- strict semantic precedence, and keeps only the exact platform asset.

local Release = {}

local REPO_HOST = "https://github.com/portemon-nitro/portemon"
local API_HOST = "https://api.github.com/repos/portemon-nitro/portemon"

---@class ReleaseCandidate
---@field version string selected version without its tag prefix
---@field releaseUrl string exact selected release page
---@field assetName string exact selected platform asset file name
---@field assetUrl string exact selected platform asset download URL
---@field size integer exact selected asset byte count
---@field sha256 string? lowercase selected asset digest, nil when manual-only

local PLATFORM_SUFFIX = {
  windows = "-windows-x86_64.zip",
  linux = "-linux-x86_64.AppImage",
  android = "-android.apk",
  macos = "-macos-universal.zip",
  ios = "-ios-arm64.ipa",
}

local MAX_PAGE_BYTES = 4 * 1024 * 1024
local MAX_ASSET_NAME_BYTES = 256

---@param version string
---@param osName string
---@return string?
function Release.assetName(version, osName)
  local suffix = PLATFORM_SUFFIX[osName]
  if type(version) ~= "string" or version == "" or suffix == nil then
    return nil
  end
  return "portemon-nitro-v" .. version .. suffix
end

---@param value string
---@return boolean
local function isDotIdentifiers(value)
  if type(value) ~= "string" or value == "" then
    return false
  end
  for part in value:gmatch("[^%.]+") do
    if part == "" or part:find("[^0-9A-Za-z%-]") ~= nil then
      return false
    end
  end
  -- Reject empty segments such as "a..b" or leading/trailing dots.
  local rebuilt = {}
  for part in value:gmatch("[^%.]+") do
    rebuilt[#rebuilt + 1] = part
  end
  return table.concat(rebuilt, ".") == value
end

---@param identifier string
---@return boolean
local function isNumericIdentifier(identifier)
  return identifier:find("^%d+$") ~= nil
end

---@param identifier string
---@return boolean
local function hasLeadingZero(identifier)
  return #identifier > 1 and identifier:sub(1, 1) == "0"
end

---@class ReleasePrereleaseIdentifier
---@field numeric boolean true for numeric identifiers
---@field text string raw identifier text

---@class ReleaseParsedVersion
---@field major string digit run without leading zeros
---@field minor string digit run without leading zeros
---@field patch string digit run without leading zeros
---@field prerelease ReleasePrereleaseIdentifier[]? dot-separated prerelease identifiers

---@param version string
---@return ReleaseParsedVersion? parsed core and prerelease, nil when the version is not strict
local function parse(version)
  if type(version) ~= "string" then
    return nil
  end
  local buildAt = version:find("+", 1, true)
  local coreAndPrerelease = version
  local build = nil
  if buildAt ~= nil then
    coreAndPrerelease = version:sub(1, buildAt - 1)
    build = version:sub(buildAt + 1)
    if not isDotIdentifiers(build) then
      return nil
    end
  end
  local dashAt = coreAndPrerelease:find("-", 1, true)
  local core = coreAndPrerelease
  local prereleaseText = nil
  if dashAt ~= nil then
    core = coreAndPrerelease:sub(1, dashAt - 1)
    prereleaseText = coreAndPrerelease:sub(dashAt + 1)
    if not isDotIdentifiers(prereleaseText) then
      return nil
    end
  end
  local major, minor, patch = core:match("^(%d+)%.(%d+)%.(%d+)$")
  if major == nil then
    return nil
  end
  for _, number in ipairs({ major, minor, patch }) do
    if not isNumericIdentifier(number) or hasLeadingZero(number) then
      return nil
    end
  end
  local prerelease = nil
  if prereleaseText ~= nil then
    prerelease = {}
    for identifier in prereleaseText:gmatch("[^%.]+") do
      if isNumericIdentifier(identifier) then
        if hasLeadingZero(identifier) then
          return nil
        end
        prerelease[#prerelease + 1] = { numeric = true, text = identifier }
      else
        prerelease[#prerelease + 1] = { numeric = false, text = identifier }
      end
    end
    if #prerelease == 0 then
      return nil
    end
  end
  return { major = major, minor = minor, patch = patch, prerelease = prerelease }
end

---@param left string longer or shorter digit run without leading zeros
---@param right string
---@return integer -1 when left is smaller, 1 when larger, 0 when equal
local function compareDigits(left, right)
  if #left ~= #right then
    return #left < #right and -1 or 1
  end
  if left == right then
    return 0
  end
  return left < right and -1 or 1
end

---@param a string
---@param b string
---@return integer? -1, 0, 1, or nil when either version is not strict
function Release.compare(a, b)
  local left, right = parse(a), parse(b)
  if left == nil or right == nil then
    return nil
  end
  for _, key in ipairs({ "major", "minor", "patch" }) do
    local order = compareDigits(left[key], right[key])
    if order ~= 0 then
      return order
    end
  end
  local leftPre, rightPre = left.prerelease, right.prerelease
  if leftPre == nil and rightPre == nil then
    return 0
  end
  if leftPre == nil then
    return 1
  end
  if rightPre == nil then
    return -1
  end
  local count = math.min(#leftPre, #rightPre)
  for index = 1, count do
    local leftId, rightId = leftPre[index], rightPre[index]
    if leftId.numeric and rightId.numeric then
      local order = compareDigits(leftId.text, rightId.text)
      if order ~= 0 then
        return order
      end
    elseif leftId.numeric ~= rightId.numeric then
      return leftId.numeric and -1 or 1
    else
      if leftId.text ~= rightId.text then
        return leftId.text < rightId.text and -1 or 1
      end
    end
  end
  if #leftPre == #rightPre then
    return 0
  end
  return #leftPre < #rightPre and -1 or 1
end

---@class ReleaseAsset
---@field name string exact asset file name
---@field state string? upload state, "uploaded" when downloadable
---@field size integer? exact asset byte count
---@field browser_download_url string? exact download URL
---@field digest string? raw digest field, "sha256:<hex>" when present

---@class ReleaseRow
---@field tag_name string? raw tag name with its v prefix
---@field html_url string? exact release page URL
---@field draft boolean? true when the row must never surface as a candidate
---@field assets ReleaseAsset[]? release asset entries

---@param bytes string
---@param limitBytes integer?
---@return ReleaseRow[]? rows, nil when the body is not a clean release list
function Release.decodePage(bytes, limitBytes)
  local limit = limitBytes or MAX_PAGE_BYTES
  if type(bytes) ~= "string" or #bytes > limit then
    return nil, "release page is over its bound"
  end
  local json = require("app.src.launcher.update.vendor.dkjson")
  local value, position, failure = json.decode(bytes)
  if failure ~= nil or type(value) ~= "table" then
    return nil, failure or "release page is not a list"
  end
  local count = #value
  for key in pairs(value) do
    if type(key) ~= "number" or key % 1 ~= 0 or key < 1 or key > count then
      return nil, "release page is not a list"
    end
  end
  if type(position) == "number" and bytes:sub(math.floor(position)):find("^%s*$") == nil then
    return nil, "release page carries trailing text"
  end
  return value
end

---@param value string
---@return string percent-encoded path segment, keeping the characters GitHub prints literally
local function encodeSegment(value)
  return (
    value:gsub("[^A-Za-z0-9%._~%+%-]", function(byte)
      return string.format("%%%02X", string.byte(byte))
    end)
  )
end

---@param version string
---@return string exact release page for the version
local function releasePage(version)
  return REPO_HOST .. "/releases/tag/v" .. encodeSegment(version)
end

---@param version string
---@param assetName string
---@return string exact download URL for the asset
local function assetPage(version, assetName)
  return REPO_HOST .. "/releases/download/v" .. encodeSegment(version) .. "/" .. encodeSegment(assetName)
end

---@param digest unknown
---@return string? lowercase digest, nil when absent or malformed
local function normalizeDigest(digest)
  if digest == nil then
    return nil
  end
  if type(digest) ~= "string" then
    return nil
  end
  local hex = digest:match("^sha256:([0-9A-Fa-f][0-9A-Fa-f]+)$")
  if hex == nil or #hex ~= 64 then
    return nil
  end
  return hex:lower()
end

---@param size unknown
---@return boolean
local function isPositiveSize(size)
  return type(size) == "number" and size % 1 == 0 and size > 0 and size < math.huge
end

---@param row unknown
---@param version string
---@param assetName string
---@return ReleaseAsset? matching uploaded asset, nil when absent
---@return boolean ambiguity flag that is true when several assets match the platform
local function matchAsset(row, version, assetName)
  if type(row) ~= "table" or type(row.assets) ~= "table" then
    return nil, false
  end
  local found = nil
  local matches = 0
  for _, asset in ipairs(row.assets) do
    if type(asset) == "table" and asset.name == assetName then
      matches = matches + 1
      found = asset
    end
  end
  if matches == 0 then
    return nil, false
  end
  if matches > 1 then
    return nil, true
  end
  local asset = found
  if asset == nil then
    return nil, false
  end
  if asset.state ~= "uploaded" then
    return nil, false
  end
  if not isPositiveSize(asset.size) then
    return nil, false
  end
  if #assetName > MAX_ASSET_NAME_BYTES then
    return nil, false
  end
  if asset.browser_download_url ~= assetPage(version, assetName) then
    return nil, false
  end
  return asset, false
end

---@param implicit unknown
---@return boolean true when the row must never surface as a candidate
local function isDraftRow(implicit)
  return type(implicit) == "table" and implicit.draft == true
end

---@param installed string
---@param osName string
---@param releases ReleaseRow[]?
---@return ReleaseCandidate? fresh immutable record, or nil when no automatic candidate exists
function Release.select(installed, osName, releases)
  if parse(installed) == nil or type(releases) ~= "table" then
    return nil
  end
  local assetName = Release.assetName("x", osName)
  if assetName == nil then
    return nil
  end
  local best = nil
  local bestOrder = nil
  for _, row in ipairs(releases) do
    if type(row) == "table" and not isDraftRow(row) and type(row.tag_name) == "string" then
      local version = row.tag_name:match("^v(.+)$")
      if version ~= nil and parse(version) ~= nil then
        local order = Release.compare(version, installed)
        if order == 1 and row.html_url == releasePage(version) then
          local expected = Release.assetName(version, osName)
          if expected ~= nil then
            local asset, ambiguous = matchAsset(row, version, expected)
            if not ambiguous and asset ~= nil then
              -- A release without a usable digest stays visible for the
              -- manual path; only a fully exact asset auto-installs.
              if best == nil then
                best = {
                  version = version,
                  releaseUrl = row.html_url,
                  assetName = expected,
                  assetUrl = asset.browser_download_url,
                  size = asset.size,
                  sha256 = normalizeDigest(asset.digest),
                }
                bestOrder = version
              else
                local against = Release.compare(version, assert(bestOrder, "a ranked candidate carries its version"))
                if against == 1 then
                  best = {
                    version = version,
                    releaseUrl = row.html_url,
                    assetName = expected,
                    assetUrl = asset.browser_download_url,
                    size = asset.size,
                    sha256 = normalizeDigest(asset.digest),
                  }
                  bestOrder = version
                elseif against == 0 and version ~= bestOrder then
                  -- Equal precedence with distinct version tags cannot
                  -- identify one exact package, so no automatic candidate.
                  return nil
                end
              end
            end
          end
        end
      end
    end
  end
  if best == nil then
    return nil
  end
  return {
    version = best.version,
    releaseUrl = best.releaseUrl,
    assetName = best.assetName,
    assetUrl = best.assetUrl,
    size = best.size,
    sha256 = best.sha256,
  }
end

Release.API_HOST = API_HOST
Release.REPO_HOST = REPO_HOST
Release.MAX_PAGE_BYTES = MAX_PAGE_BYTES

return Release
