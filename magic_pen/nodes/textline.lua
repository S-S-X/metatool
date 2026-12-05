--
-- Register textline for Magic pen
--

local S = minetest.get_translator("magic_pen")

local definition = {
	name = 'textline',
	nodes = "textline:text",
	group = 'text',
	protection_bypass_read = "interact",
}

function definition:copy(node, pos, player)
	local meta = minetest.get_meta(pos)
	return {
		description = S("Textline at @1", minetest.pos_to_string(pos)),
		content = meta:get("text"),
	}
end

return definition
