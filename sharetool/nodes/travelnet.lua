--
-- Register travelnet for sharetool
--

local S = minetest.get_translator("sharetool")

local definition = {
	name = 'travelnet',
	nodes = {
		'travelnet:travelnet',
		'travelnet:travelnet_red',
		'travelnet:travelnet_blue',
		'travelnet:travelnet_green',
		'travelnet:travelnet_black',
		'travelnet:travelnet_white',
		'locked_travelnet:travelnet',
		'travelnet:travelnet_private',
		'travelnet:elevator',
	},
	group = 'shared travelnet',
}

local travelnet_nodes = {}
for _,name in ipairs(definition.nodes) do
	travelnet_nodes[name] = true
end

-- get namespace defined at sharetool init.lua
local ns = metatool.ns('sharetool')

local function is_valid_pos(pos)
	return type(pos) == "table" and type(pos.x) == "number" and type(pos.y) == "number" and type(pos.z) == "number"
end

local function get_node(pos)
	local node = minetest.get_node_or_nil(pos)
	if not node then
		local vm = VoxelManip()
		vm:read_from_map(pos, pos)
		node = minetest.get_node_or_nil(pos)
	end
	return node
end

local E_SUCCESS = 0
local E_METADATA = 1
local E_DATABASE = 2
local E_NODENAME = 3
local E_DUPLICATE = 4
local E_TIMESTAMP = 5
local E_POSITION = 6
local E_ENGINE = 7
local function add_problem(t, data, code, description)
	table.insert(t.problems, {
		is_valid_pos(data.pos) and metatool.util.pos_to_string(data.pos) or "?",
		data.station or "?", data.network or "?", data.owner or "?", description,
	})
	local travelnets = travelnet.get_travelnets(data.owner, true)
	table.insert(t.problems_data, {
		code = code, pos = data.pos,
		station = data.station, network = data.network, owner = data.owner,
		netref = data.owner and data.network and travelnets[data.network],
	})
end

local function check_station_node(t, owner, network, station, data)
	if type(data) == "table" and is_valid_pos(data.pos) then
		local stdata = { pos = data.pos, owner = owner, network = network, station = station }
		local meta = minetest.get_meta(stdata.pos)
		local metaowner = meta:get("owner")
		local metanetwork = meta:get("station_network")
		local metastation = meta:get("station_name")
		if owner ~= metaowner then
			add_problem(t, stdata, E_METADATA, S("Meta owner: @1", tostring(metaowner)))
		end
		if metaowner and not ns.player_exists(metaowner) then
			add_problem(t, stdata, E_METADATA, S("Meta owner account not found"))
		end
		if network ~= metanetwork then
			add_problem(t, stdata, E_METADATA, S("Meta network: @1", tostring(metanetwork)))
		end
		if station ~= metastation then
			add_problem(t, stdata, E_METADATA, S("Meta station: @1", tostring(metastation)))
		end
		local node = get_node(stdata.pos)
		if node and not travelnet_nodes[node.name] then
			add_problem(t, stdata, E_NODENAME, S("Wrong node: @1", tostring(node.name)))
		elseif not node then
			add_problem(t, stdata, E_ENGINE, S("Could not load node for position"))
		end
	end
end

local function check_station_data(t, owner, network, station, data)
	if type(data) ~= "table" then
		local stdata = { owner = owner, network = network, station = station }
		add_problem(t, stdata, E_DATABASE, S("Invalid data type: @1", type(data)))
		return
	end
	local stdata = { pos = data.pos, owner = owner, network = network, station = station }
	if type(data.timestamp) ~= "number" then
		add_problem(t, stdata, E_TIMESTAMP, S("Invalid timestamp type: @1", type(data.timestamp)))
	end
	if type(data.pos) ~= "table" then
		add_problem(t, stdata, E_POSITION, S("Invalid pos type: @1", type(data.pos)))
	elseif not is_valid_pos(data.pos) then
		add_problem(t, stdata, E_POSITION,
			S("Invalid pos axis type @1,@2,@3", type(data.pos.x), type(data.pos.y), type(data.pos.z))
		)
	end
end

local function find_duplicates(t, stdata)
	local travelnets = travelnet.get_travelnets(stdata.owner, true)
	local netref = travelnets[stdata.network]
	local checked = {}
	for station, data in pairs(netref) do
		if type(data) == "table" and is_valid_pos(data.pos) then
			local id = minetest.hash_node_position(data.pos)
			if checked[id] then
				add_problem(t,
					{ pos = data.pos, owner = stdata.owner, network = stdata.network, station = station },
					E_DUPLICATE, S("Duplicate station: @1", checked[id])
				)
			else
				checked[id] = station
			end
		end
	end
end

local function find_invalid_nodes(t, stdata)
	local travelnets = travelnet.get_travelnets(stdata.owner, true)
	local netref = travelnets[stdata.network]
	for station, data in pairs(netref) do
		check_station_data(t, stdata.owner, stdata.network, station, data)
		if type(data) == "table" and is_valid_pos(data.pos) then
			check_station_node(t, stdata.owner, stdata.network, station, data)
		end
	end
end

local function find_problems(pos)
	local results = { problems = {}, problems_data = {} }
	local meta = minetest.get_meta(pos)
	local owner = meta:get("owner")
	local network = meta:get("station_network")
	local station = meta:get("station_name")
	local stdata = { pos = pos, owner = owner, network = network, station = station }
	if not ns.player_exists(owner) then
		add_problem(results, stdata, E_ENGINE, S("Owner account not found"))
	end
	local travelnets = travelnet.get_travelnets(owner)
	if not owner then
		add_problem(results, stdata, E_METADATA, S("Invalid owner meta"))
	elseif type(travelnets) ~= "table" then
		add_problem(results, stdata, E_DATABASE, S("All networks missing"))
	elseif not network then
		add_problem(results, stdata, E_METADATA, S("Invalid network meta"))
	elseif type(travelnets[network]) ~= "table" then
		add_problem(results, stdata, E_DATABASE, S("Network not found"))
	else
		find_duplicates(results, stdata)
		find_invalid_nodes(results, stdata)
	end
	return results
end

metatool.form.register_form("sharetool:validate-travelnet", {
	on_create = function(player, data)
		local error_count = 0
		for _, problem in ipairs(data.problems_data) do
			if problem.code ~= E_SUCCESS then
				error_count = error_count + 1
			end
		end
		local form = metatool.form.Form({
			width = 10,
			height = 8,
		}):raw(
			("label[0.2,0.7;%s]"):format(minetest.formspec_escape(error_count > 0
				and S("Network validation for @1 owned by @2 failed", data.network, data.owner)
				or S("Network validation for @1 owned by @2 passed", data.network, data.owner)
			))
		):table({
			name = "problems", label = S("Problems found:"),
			y = 2, h = 5,
			columns = {S("pos"), S("station"), S("net"), S("owner"), S("problem")},
			values = data.problems
		}):button({
			label = S("Remove invalid"), name = "rm_invalid",
			y = 7, h = 0.8, xidx = 1, xcount = 3,
		}):button({
			label = S("Remove duplicates"), name = "rm_duplicates",
			y = 7, h = 0.8, xidx = 2, xcount = 3,
		}):button({
			label = S("Cancel"), name = "cancel", exit = true,
			y = 7, h = 0.8, xidx = 3, xcount = 3,
		})
		return form
	end,
	on_receive = function(player, fields, data)
		if fields.rm_invalid and data.problems_data then
			for index, problem in ipairs(data.problems_data) do
				if problem.code == E_NODENAME and problem.netref and problem.station then
					-- Remove stations without valid node from database
					problem.netref[problem.station] = nil
					-- Update problems data, mark problem as fixed
					problem.code = E_SUCCESS
					data.problems[index][5] = S("FIXED: invalid node")
				end
			end
			return false
		elseif fields.rm_duplicates and data.problems_data then
			for index, problem in ipairs(data.problems_data) do
				if problem.code == E_DUPLICATE and problem.netref and problem.station then
					-- Remove stations without valid node from database
					problem.netref[problem.station] = nil
					-- Update problems data, mark problem as fixed
					problem.code = E_SUCCESS
					data.problems[index][5] = S("FIXED: duplicate station")
				end
			end
			return false
		end
	end,
})

metatool.form.register_form("sharetool:transfer-travelnet", {
	on_create = function(player, data)
		local form = metatool.form.Form({
			width = 8,
			height = 4.5,
		}):raw(
			("label[0.2,0.7;%s]"):format(minetest.formspec_escape(
				S("Transfer travelnet ownership at @1 owned by @2", metatool.util.pos_to_string(data.pos), data.owner)
			))
		):raw(
			("label[0.2,1.4;%s]"):format(minetest.formspec_escape(S("Does not mark travelnet as shared")))
		):field({
			name = "owner", label = S("New owner:"), default = ns.shared_account,
			x = 1, y = 2.1, w = 3.9, h = 0.8
		}):button({
			label = S("Transfer"), name = "transfer",
			y = 3.5, h = 0.8, xidx = 1, xcount = 3,
		}):button({
			label = S("Validate"), name = "validate",
			y = 3.5, h = 0.8, xidx = 2, xcount = 3,
		}):button({
			label = S("Cancel"), name = "cancel", exit = true,
			y = 3.5, h = 0.8, xidx = 3, xcount = 3,
		})
		return form
	end,
	on_receive = function(player, fields, data)
		if fields.transfer and fields.owner then
			local name = player:get_player_name()
			if not ns.player_exists(fields.owner) then
				minetest.chat_send_player(name, S("Player @1 not found, transfer failed", fields.owner or "?"))
				return false
			end
			-- All checks passed, transfer ownership
			if ns:set_travelnet_owner(data.pos, player, fields.owner) then
				minetest.chat_send_player(name,
					S("Ownership transfer completed, travelnet is now owned by @1", fields.owner)
				)
			end
		elseif fields.validate then
			local problems = find_problems(data.pos)
			data.problems = problems.problems
			data.problems_data = problems.problems_data
			return "sharetool:validate-travelnet"
		end
		return true
	end,
})

function definition:before_read(pos, player)
	if ns:can_bypass(pos, player, 'owner') or metatool.before_read(self, pos, player, true) then
		-- Player is allowed to bypass protections or operate in area
		return true
	end
	return false
end

function definition:before_write(pos, player)
	if ns:can_bypass(pos, player, 'owner') or metatool.before_write(self, pos, player, true) then
		-- Player is allowed to bypass protections or operate in area
		return true
	end
	return false
end

function definition:before_info(pos, player)
	if ns:can_bypass(pos, player, 'owner') or metatool.before_read(self, pos, player, true) then
		-- Player is allowed to bypass protections or operate in area
		return true
	end
	return false
end

function definition:copy(node, pos, player)
	-- Copy function does not really copy anything here
	-- but instead it will claim ownership of pointed
	-- node and mark it as shared node.

	-- Change ownership to player and mark as shared node
	local success = ns:set_travelnet_owner(pos, player, player:get_player_name())
	if success then
		ns.mark_shared(minetest.get_meta(pos))
	end
	return {
		success = success,
		description = S("Claimed ownership of @1 at @2", node.name, minetest.pos_to_string(pos))
	}
end

function definition:paste(node, pos, player, data)
	-- Paste function does not really paste anything here
	-- but instead it will restore ownership of pointed
	-- node and mark it as shared node

	-- Change ownership to shared account and mark as shared node
	local success = ns:set_travelnet_owner(pos, player)
	if success then
		ns.mark_shared(minetest.get_meta(pos))
	end
	return {
		success = success,
		description = S("Claimed ownership of @1 at @2", node.name, minetest.pos_to_string(pos))
	}
end

function definition:info(node, pos, player, itemstack)
	local meta = minetest.get_meta(pos)
	local owner = meta:get("owner")
	local network = meta:get("station_network")
	local station = meta:get("station_name")
	if not owner or not network or not station then
		-- Either metadata is broken or travelnet is not yet configured
		minetest.chat_send_player(player:get_player_name(),
			S(
			"Station data for @1 in network @2 owned by @3 not found, is this travelnet configured properly?",
			station or "?", network or "?", owner or "?"
			)
		)
		return
	end
	metatool.form.show(player, "sharetool:transfer-travelnet", {
		pos = pos,
		node = node,
		owner = owner,
		network = network,
		station = station,
	})
end

return definition
