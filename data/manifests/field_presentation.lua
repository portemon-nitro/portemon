-- Project-owned field presentation tuning. resizeCompensation controls how much
-- window-height growth becomes additional visible world instead of larger map
-- pixels: 0 keeps current framing, 1 keeps approximate pixel size. input is the
-- single bindings table for the semantic Action/Cancel/Menu keyboard aliases;
-- gamepad tokens arrive already normalized from the host input record as
-- printed letters (never raw positions) and resolve through the same
-- semantic buttons.

return {
  fieldScale = {
    baseCameraZoom = 1,
    minCameraZoom = 0.5,
    maxCameraZoom = 1.5,
    referenceHeight = 600,
    resizeCompensation = 0.7,
  },
  input = {
    action = { "space", "return", "kpenter" },
    cancel = { "backspace", "delete", "escape" },
    menu = { "tab" },
  },
}
