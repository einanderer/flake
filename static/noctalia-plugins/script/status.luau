--!nonstrict
-- Shows the status lines of the configured command. The command runs for as
-- long as the widget exists and prints one JSON object per line:
-- { text, tooltip, class }. An empty text hides the widget.

local command = noctalia.getConfig("command")
local glyph = noctalia.getConfig("glyph")

-- Palette role per class; any other class keeps the bar's text color.
local colors = {
  error = "error",
  stale = "tertiary",
  offline = "outline",
}

local function show(line)
  local status = noctalia.json.decode(line)
  if type(status) ~= "table" then
    return
  end
  local text = status.text or ""
  barWidget.setVisible(text ~= "")
  barWidget.setText(text)
  barWidget.setColor(colors[status.class] or "on_surface")
  barWidget.setTooltip(status.tooltip)
end

if glyph ~= "" then
  barWidget.setGlyph(glyph)
end
barWidget.setVisible(false)
noctalia.runStream(command, show)

-- Nothing to poll: the stream drives the widget.
function update()
  noctalia.setUpdateInterval(60000)
end
