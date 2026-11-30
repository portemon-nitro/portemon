-- FieldGrid centres the 32-tile permission cell on the map model origin: tile
-- centres run from -15.5 to +15.5, one unit per tile.

local Assert = require("tests.support.Assert")
local FieldGrid = require("libs.hgss.src.world.FieldGrid")

return {
  tests = {
    ["tile (0,0) centre is the cell's north-west corner"] = function()
      local x, z = FieldGrid.tileCenterToWorld(0, 0)
      Assert.equal(x, -15.5)
      Assert.equal(z, -15.5)
    end,

    ["tile (31,31) centre is the cell's south-east corner"] = function()
      local x, z = FieldGrid.tileCenterToWorld(31, 31)
      Assert.equal(x, 15.5)
      Assert.equal(z, 15.5)
    end,

    ["adjacent tiles are one world unit apart"] = function()
      local x0 = FieldGrid.tileCenterToWorld(4, 14)
      local x1 = FieldGrid.tileCenterToWorld(5, 14)
      Assert.equal(x1 - x0, 1)
      local _, z0 = FieldGrid.tileCenterToWorld(4, 14)
      local _, z1 = FieldGrid.tileCenterToWorld(4, 15)
      Assert.equal(z1 - z0, 1)
    end,

    -- Presented-frame picking unprojects host points into world space and
    -- must recover permission-local coordinates through this owner, not a
    -- duplicated literal offset: world (x, z) maps to local (x + 16, z + 16)
    -- so tile centres land back on index + 0.5.
    ["world to local inverts tile centres to index plus one half"] = function()
      Assert.notNil(FieldGrid.worldToLocal, "the continuous world-to-local inverse is required for picking")
      local lx, lz = FieldGrid.worldToLocal(-15.5, -15.5)
      Assert.near(lx, 0.5, 1e-9, "north-west centre x")
      Assert.near(lz, 0.5, 1e-9, "north-west centre z")
      local ex, ez = FieldGrid.worldToLocal(15.5, 15.5)
      Assert.near(ex, 31.5, 1e-9, "south-east centre x")
      Assert.near(ez, 31.5, 1e-9, "south-east centre z")
    end,

    ["world to local handles negative coordinates and exact cell edges"] = function()
      Assert.notNil(FieldGrid.worldToLocal, "the continuous world-to-local inverse is required for picking")
      local ox, oz = FieldGrid.worldToLocal(-16, -16)
      Assert.near(ox, 0, 1e-9, "cell origin x")
      Assert.near(oz, 0, 1e-9, "cell origin z")
      -- Flooring the continuous coordinate only after the geometric
      -- intersection recovers the tile; the helper itself stays continuous.
      local bx, bz = FieldGrid.worldToLocal(-16.5, 3.25)
      Assert.near(bx, -0.5, 1e-9, "negative fractional x")
      Assert.near(bz, 19.25, 1e-9, "positive fractional z")
    end,
  },
}
