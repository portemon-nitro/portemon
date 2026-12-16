-- Synthetic G2D multi-cell and multi-animation banks (NCER/NANR containers)
-- for producer tests: compact encoders that mirror the source layouts the
-- decoder reads, so fixtures can carry many cells and animations.

local G2dBankFixture = {}

local function u16(v)
  return string.char(v % 256, math.floor(v / 256) % 256)
end
local function u32(v)
  return string.char(v % 256, math.floor(v / 256) % 256, math.floor(v / 65536) % 256, math.floor(v / 16777216) % 256)
end
local function swap4(s)
  return s:reverse()
end

local function container(magic, blocks)
  local body = {}
  local size = 0x10
  for _, blk in ipairs(blocks) do
    body[#body + 1] = blk
    size = size + #blk
  end
  return magic .. string.char(0xFF, 0xFE) .. u16(0x0100) .. u32(size) .. u16(0x10) .. u16(#blocks) .. table.concat(body)
end

local function block(magic, payload)
  return swap4(magic) .. u32(8 + #payload) .. payload
end

-- A multi-cell OBJ bank: each entry is one cell carrying its own object list.
-- Objects may also carry optional raw bit fields: attr0extra is OR-ed into
-- attr0 (affine 0x0100, disabled 0x0200, obj-mode 0x0400/0x0800/0x0C00,
-- mosaic 0x1000, 256-color 0x2000) and attr2extra into attr2 (priority
-- 0x0400/0x0800). Both default to 0 and leave existing fixtures unchanged.
---@param cellObjs table[][] one object list per cell
---@return string
function G2dBankFixture.cellBank(cellObjs)
  local meta, attr = {}, {}
  local offset = 0
  for _, objs in ipairs(cellObjs) do
    meta[#meta + 1] = u16(#objs) .. u16(0) .. u32(offset)
    offset = offset + #objs * 6
  end
  for _, objs in ipairs(cellObjs) do
    for _, o in ipairs(objs) do
      attr[#attr + 1] = u16((o.y % 256) + (o.shape or 0) * 16384 + (o.attr0extra or 0))
        .. u16((o.x % 512) + (o.flipH and 4096 or 0) + (o.flipV and 8192 or 0) + (o.size or 0) * 16384)
        .. u16(o.tile + o.pal * 4096 + (o.attr2extra or 0))
    end
  end
  return container("RECN", {
    block(
      "CEBK",
      u16(#cellObjs)
        .. u16(0)
        .. u32(0x18)
        .. u32(0)
        .. string.rep("\0", 12)
        .. table.concat(meta)
        .. table.concat(attr)
    ),
  })
end

-- A multi-animation bank: each entry is either a cell index, a list of
-- frames, `{ animType = type, frames = frames, playMode = mode }` for an
-- explicit animation type, or `{ frames = frames, playMode = mode }` for a
-- default type-0 animation with an explicit NNS play mode (1 = forward,
-- 2 = forward_loop, 3 = reverse, 4 = reverse_loop; default 1). Type 0
-- entries keep the compact 2-byte cell records; type 1 entries emit full
-- 16-byte SRT records (cell/rotation/unit-scale/translate by default).
-- Mirrors the source animation table while keeping simple fixtures
-- compact.
---@param animCells (integer|table[]|table)[] one cell index, frame list, or typed entry per animation
---@return string
function G2dBankFixture.animBank(animCells)
  local normalized = {}
  local totalFrames = 0
  for _, entry in ipairs(animCells) do
    local animType, animationFrames, playMode
    if type(entry) == "table" and (entry.animType ~= nil or entry.frames ~= nil) then
      animType, animationFrames = entry.animType or 0, entry.frames
      playMode = entry.playMode or 1
    else
      animType = 0
      animationFrames = type(entry) == "table" and entry or { { cell = entry, duration = 3 } }
      playMode = 1
    end
    normalized[#normalized + 1] = { animType = animType, frames = animationFrames, playMode = playMode }
    totalFrames = totalFrames + #animationFrames
  end
  local count = #normalized
  local anims, frames, data = {}, {}, {}
  local frameCursor = 0
  local dataBytes = 0
  for _, source in ipairs(normalized) do
    anims[#anims + 1] = u32(#source.frames) .. u16(source.animType) .. u16(1) .. u32(source.playMode) ..
      u32(frameCursor * 8)
    for _, frame in ipairs(source.frames) do
      frames[#frames + 1] = u32(dataBytes) .. u16(frame.duration) .. u16(0)
      if source.animType == 1 then
        data[#data + 1] = u16(frame.cell) .. u16(frame.rot or 0) ..
          u32(frame.scaleW or 4096) .. u32(frame.scaleH or 4096) ..
          u16((frame.tx or 0) % 65536) .. u16((frame.ty or 0) % 65536)
        dataBytes = dataBytes + 16
      else
        data[#data + 1] = u16(frame.cell)
        dataBytes = dataBytes + 2
      end
      frameCursor = frameCursor + 1
    end
  end
  local animsOffset = 0x18
  local framesOffset = animsOffset + 16 * count
  local dataOffset = framesOffset + 8 * totalFrames
  return container("RNAN", {
    block(
      "ABNK",
      u16(count)
        .. u16(totalFrames)
        .. u32(animsOffset)
        .. u32(framesOffset)
        .. u32(dataOffset)
        .. string.rep("\0", 8)
        .. table.concat(anims)
        .. table.concat(frames)
        .. table.concat(data)
    ),
  })
end

return G2dBankFixture
