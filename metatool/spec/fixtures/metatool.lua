
mineunit:set_modpath("metatool", "../metatool")

_G.metatool = {}
_G.metatool.S = string.format
_G.metatool.configuration_file = fixture_path("metatool.cfg")

core.register_node(":testnode1", {})
core.register_node(":testnode2", {})
core.register_node(":testnode3", {})
