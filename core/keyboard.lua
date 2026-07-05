local app = require "soluna.app"
local mattext = require "soluna.material.text"
local matquad = require "soluna.material.quad"
local font = require "soluna.font"
local ui = require "core.rules".ui.editbox
local editbox = require "core.editbox"
local utf8 = utf8

global assert, print

local fontcobj = font.cobj()
local CURRENT_EDITBOX
local CURSOR_SPEED <const> = ui.cursor_speed
local CURSOR_COLOR <const> = ui.cursor_color
local PREEDIT_COLOR <const> = ui.preedit_color
local SELECTION_COLOR <const> = ui.selection_color or 0x664f7dff
local LINE_HEIGHT <const> = ui.line_height

local KEY_A <const> = 65
local KEY_C <const> = 67
local KEY_R <const> = 82
local KEY_V <const> = 86
local KEY_X <const> = 88
local KEY_Y <const> = 89
local KEY_Z <const> = 90
local KEY_ESC <const> = 256
local KEY_ENTER <const> = 257
local KEY_LEFT_SHIFT <const> = 340
local KEY_LEFT_CONTROL <const> = 341
local KEY_LEFT_SUPER <const> = 343
local KEY_RIGHT_SHIFT <const> = 344
local KEY_RIGHT_CONTROL <const> = 345
local KEY_RIGHT_SUPER <const> = 347

local MODIFIER_SHIFT <const> = 0x1
local MODIFIER_CTRL <const> = 0x2
local MODIFIER_SUPER <const> = 0x8
local KEYSTATE_RELEASE <const> = 0
local KEYSTATE_PRESS <const> = 1
local KEYSTATE_REPEAT <const> = 2

local keyboard = {}

local modifier_state = {
	shift = false,
	ctrl = false,
	super = false,
}

local modifier_key = {
	[KEY_LEFT_SHIFT] = "shift",
	[KEY_RIGHT_SHIFT] = "shift",
	[KEY_LEFT_CONTROL] = "ctrl",
	[KEY_RIGHT_CONTROL] = "ctrl",
	[KEY_LEFT_SUPER] = "super",
	[KEY_RIGHT_SUPER] = "super",
}

local function current_modifiers()
	local modifiers = 0
	if modifier_state.shift then
		modifiers = modifiers | MODIFIER_SHIFT
	end
	if modifier_state.ctrl then
		modifiers = modifiers | MODIFIER_CTRL
	end
	if modifier_state.super then
		modifiers = modifiers | MODIFIER_SUPER
	end
	return modifiers
end

local function update_modifiers(modifiers)
	modifier_state.shift = modifiers & MODIFIER_SHIFT ~= 0
	modifier_state.ctrl = modifiers & MODIFIER_CTRL ~= 0
	modifier_state.super = modifiers & MODIFIER_SUPER ~= 0
end

local function update_modifier_key(keycode, state)
	local field = modifier_key[keycode]
	if not field then
		return
	end
	modifier_state[field] = state ~= KEYSTATE_RELEASE
	return true
end

local function command_modifier(modifiers)
	return ((modifiers or 0) & (MODIFIER_CTRL | MODIFIER_SUPER)) ~= 0
end

local function normalize_command_key(keycode)
	if keycode and keycode >= 97 and keycode <= 122 then
		return keycode - 32
	end
	return keycode
end

local function reset_cursor(desc)
	desc.cursor_ticker = -CURSOR_SPEED
end

local function changed(desc)
	desc.label = nil
	reset_cursor(desc)
end

local function handle_command(desc, keycode, state)
	if state ~= KEYSTATE_PRESS then
		return true
	end
	keycode = normalize_command_key(keycode)
	local editor = desc.editor
	if keycode == KEY_A then
		editor:select_all()
		reset_cursor(desc)
	elseif keycode == KEY_C then
		local text = editor:copy()
		if text then
			app.set_clipboard_text(text)
		end
	elseif keycode == KEY_X then
		local text = editor:cut()
		if text then
			app.set_clipboard_text(text)
			changed(desc)
		end
	elseif keycode == KEY_V then
		return true
	elseif keycode == KEY_Z then
		if editor:undo() then
			changed(desc)
		end
	elseif keycode == KEY_Y or keycode == KEY_R then
		if editor:redo() then
			changed(desc)
		end
	else
		return false
	end
	return true
end

local function layout_align(align)
	return align or "LV"
end

local function ensure_block(desc)
	local align = layout_align(desc.align)
	local line_height = desc.line_height or LINE_HEIGHT
	if desc.block
		and desc.block_fontid == desc.fontid
		and desc.block_fontsize == desc.fontsize
		and desc.block_color == desc.color
		and desc.block_align == align
		and desc.block_line_height == line_height
	then
		return
	end
	if line_height then
		local styles = mattext.styles(fontcobj, {
			{
				font = assert(desc.fontid),
				size = assert(desc.fontsize),
				color = desc.color or 0,
				line_height = line_height,
			},
		})
		desc.block, desc.cursor_get = mattext.block(styles, align)
	else
		desc.block, desc.cursor_get = mattext.block(
			fontcobj,
			assert(desc.fontid),
			assert(desc.fontsize),
			desc.color or 0,
			align)
	end
	desc.block_fontid = desc.fontid
	desc.block_fontsize = desc.fontsize
	desc.block_color = desc.color
	desc.block_align = align
	desc.block_line_height = line_height
	desc.label = nil
end

local function selection_range(editor)
	local selection = editor:selection()
	if selection.start == selection.finish then
		return
	end
	return selection.start, selection.finish
end

local function update_selection(desc, layout)
	local start, finish = selection_range(desc.editor)
	if not start then
		desc.selection_quad = nil
		return
	end
	local line = layout:line(1)
	if not line then
		desc.selection_quad = nil
		return
	end
	local x1 = start <= line.start and line.x or layout:cursor(start)
	local x2 = finish >= line.finish and line.x + line.width or layout:cursor(finish)
	if x2 < x1 then
		x1, x2 = x2, x1
	end
	local width = x2 - x1
	if width <= 0 then
		desc.selection_quad = nil
		return
	end
	desc.selection_x = x1
	desc.selection_y = line.y
	desc.selection_quad = matquad.quad(width, line.height, SELECTION_COLOR)
end

function keyboard.setup(callback)
	function callback.key(keycode, state, modifiers)
		if modifiers then
			update_modifiers(modifiers)
		else
			if update_modifier_key(keycode, state) then
				return
			end
			modifiers = current_modifiers()
		end
		local desc = CURRENT_EDITBOX
		if not desc then
			return
		end
		if state ~= KEYSTATE_PRESS and state ~= KEYSTATE_REPEAT then
			return
		end
		if state == KEYSTATE_PRESS and keycode == KEY_ESC then
			desc.exit = false
			reset_cursor(desc)
		elseif state == KEYSTATE_PRESS and keycode == KEY_ENTER then
			desc.exit = true
			reset_cursor(desc)
		elseif command_modifier(modifiers) and handle_command(desc, keycode, state) then
			return
		elseif desc.editor:key(keycode, state, modifiers) then
			changed(desc)
		end
	end
	local function is_control_char(codepoint)
		return codepoint < 32 or (codepoint >= 127 and codepoint <= 159)
	end
	function callback.char(codepoint)
		if not CURRENT_EDITBOX or is_control_char(codepoint) or command_modifier(current_modifiers()) then
			return
		end
		if CURRENT_EDITBOX.editor:insert_text(utf8.char(codepoint)) then
			changed(CURRENT_EDITBOX)
		end
	end
	function callback.clipboard_pasted(text)
		local desc = CURRENT_EDITBOX
		if desc and desc.editor:paste(text) then
			changed(desc)
		end
	end
end

function keyboard.editbox(desc)
	CURRENT_EDITBOX = desc
	if desc then
		if not desc.editor then
			desc.editor = editbox.new(desc.text or "")
		end
		ensure_block(desc)
		if not desc.ime_font_set then
			app.set_ime_font(desc.fontname, desc.fontsize)
			desc.ime_font_set = true
		end
		local text = desc.editor:text()
		local layout = desc.cursor_get(text, desc.width, desc.height)
		local cx, cy, cw, ch, cursor, descent = layout:cursor(desc.editor:cursor_position())
		desc.cursor = cursor
		desc.text = text
		desc.layout = layout
		if not desc.label then
			desc.label = desc.block(text, desc.width, desc.height)
		end
		update_selection(desc, layout)
		local x = cx + desc.ime_x
		local y = cy + desc.ime_y - descent
		if x ~= desc.ime_rect_x or y ~= desc.ime_rect_y then
			desc.ime_rect_x = x
			desc.ime_rect_y = y
			app.set_ime_rect {
				x=x,
				y=y,
				width=cw,
				height=ch,
				text_color=PREEDIT_COLOR,
			}
		end
		local cursor_ticker = desc.cursor_ticker or -CURSOR_SPEED
		cursor_ticker = cursor_ticker + 1
		if cursor_ticker <= 0 and not desc.selection_quad then
			desc.cursor_quad = matquad.quad(cw, ch, CURSOR_COLOR)
			desc.cursor_x = cx
			desc.cursor_y = cy
		else
			desc.cursor_quad = nil
			if cursor_ticker > CURSOR_SPEED then
				cursor_ticker = -CURSOR_SPEED
			end
		end
		desc.cursor_ticker = cursor_ticker
		if desc.exit ~= nil then
			local r = desc.exit
			desc.exit = nil
			return r
		end
	else
		app.set_ime_rect(nil)
	end
end

function keyboard.position(desc, x, y)
	if not desc.layout then
		return 0
	end
	return desc.layout:hit_test(x - desc.ime_x, y - desc.ime_y)
end

return keyboard
