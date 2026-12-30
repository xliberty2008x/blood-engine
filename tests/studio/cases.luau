-- What assemble.luau must do with a sound package, a second run, missing maps and a broken package.
local studio, assemble = ...
local workspace, services = studio.env.workspace, studio.env.game
local doc = studio.decode(studio.files["package.json"])
local materials = services:GetService("MaterialService")

local function codes(report)
	local out = {}
	for _, f in report.findings do
		out[f.code] = (out[f.code] or 0) + 1
	end
	return out
end
local function count(parent, class)
	local n = 0
	for _, child in parent:GetChildren() do
		if getmetatable(child).state.class == class then
			n += 1
		end
	end
	return n
end
-- Everything in the place, to see that a run changed it or left it alone.
local function snapshot()
	local out = workspace:GetChildren()
	table.move(materials:GetChildren(), 1, #materials:GetChildren(), #out + 1, out)
	return out
end
local LIGHT = { "LightingStyle", "PrioritizeLightingQuality", "EnvironmentDiffuseScale", "EnvironmentSpecularScale", "Ambient", "OutdoorAmbient" }
local function light()
	local out = {}
	for i, name in LIGHT do
		out[i] = services:GetService("Lighting")[name]
	end
	return out
end
local function same(a, b)
	if #a ~= #b then
		return false
	end
	for i, child in a do
		if child ~= b[i] then
			return false
		end
	end
	return true
end

-- Somebody else's model carries the scene's name. It must survive and must not confuse a rebuild.
local foreign = studio.create("Model")
foreign.Name = doc.scene
foreign.Parent = workspace

local dusk = light()
local first = assemble()
for _, f in first.findings do
	print(f.level, f.code, f.at, f.message)
end
assert(first.ok, "a sound package was refused")
assert(#first.findings == 0, "a sound package with maps gives no findings")
assert(not same(dusk, light()), "the package sets the light")
assert(not services:GetService("HttpService").HttpEnabled, "the HTTP setting of the place is put back")
assert(#workspace:GetChildren() == 2 and workspace:GetChildren()[1] == foreign, "the model stands beside the other one")
local model = workspace:GetChildren()[2]
assert(count(model, "MeshPart") == #doc.pieces, "one MeshPart per piece")
assert(count(model, "Part") == #doc.lights, "one holder per light")
local triangles = 0
for _, part in model:GetChildren() do
	triangles += part:GetAttribute("faces") or 0
end
assert(triangles == doc.triangles, "every triangle arrives")
local variants = #materials:GetChildren()
assert(variants > 0, "the materials arrive")

for _ = 1, 2 do
	local before = snapshot()
	assert(assemble().ok, "another run works")
	local after = snapshot()
	assert(#after == #before and after[1] == foreign, "another run replaces the model and the materials, and nothing else")
	for i = 2, #after do
		assert(not table.find(before, after[i]), "what stands there now is new")
	end
end

-- From here on nothing may change in the place, whatever is wrong with the package.
-- The light goes back to the evening before each case, or a package's own light would hide a change.
local function darken()
	for i, name in LIGHT do
		services:GetService("Lighting")[name] = dusk[i]
	end
end
local kept = table.clone(studio.files)
local maps, sound = kept["maps.json"], kept["package.json"]
local function refused(what, code, forbidden)
	darken()
	local before = snapshot()
	studio.locked[forbidden or ""] = true
	local report = assemble()
	studio.locked[forbidden or ""] = nil
	assert(not report.ok, what .. " is an error")
	assert(not code or codes(report)[code], `{what} is reported as {code}`)
	assert(same(before, snapshot()), what .. " leaves the place as it was")
	assert(same(dusk, light()), what .. " leaves the light as it was")
	for name, data in kept do
		studio.files[name] = data
	end
end
studio.files["package.json"] = string.gsub(sound, doc.pieces[1].node, "BE99999_gone", 1)
refused("a missing mesh", "missing_node")
studio.files["package.json"] = string.gsub(sound, doc.pieces[2].node, doc.pieces[1].node, 1)
refused("one mesh in two places", "duplicate_node")
studio.files["package.json"] = string.gsub(sound, '"materials":%[.-%]', '"materials":[]', 1)
refused("a piece without its material", "missing_material")
studio.files["package.json"] = string.gsub(sound, '"triangles":(%d+)', '"triangles":1', 1)
refused("a wrong triangle count", "limit")
studio.files["package.json"] = string.gsub(sound, '"class":"%a+"', '"class":"Sun"', 1)
refused("a light that Roblox does not know", "studio")
studio.files["package.json"] = string.gsub(sound, '"ambient":%[[^,]+', '"ambient":[2', 1)
refused("an ambient light that no colour can hold", "studio")
for _, name in LIGHT do
	refused(`a place that refuses {name}`, "studio", name)
end
-- A second node with the name of the first, once beside the scene and once in it.
local glb = doc.files[1]
local function respell(change)
	local bytes = buffer.fromstring(kept[glb])
	local size = buffer.readu32(bytes, 12)
	local text = change(buffer.readstring(bytes, 20, size))
	local bin = buffer.readstring(bytes, 20 + size, buffer.len(bytes) - 20 - size)
	text ..= string.rep(" ", -#text % 4)
	local head = buffer.create(20)
	buffer.copy(head, 0, bytes, 0, 20)
	buffer.writeu32(head, 8, 20 + #text + #bin)
	buffer.writeu32(head, 12, #text)
	studio.files[glb] = buffer.tostring(head) .. text .. bin
end
local function second(name, inside)
	respell(function(text)
		local node = `"nodes":[\{"name":"{name}","mesh":1,"translation":[0,0,0]},\{"name"`
		return (string.gsub(string.gsub(text, '"nodes":%[{"name"', node, 1), '("scenes":%[{"nodes":%[)([%d,]+)', function(open, list)
			local rest = string.gsub(list, "%d+", function(i)
				return tostring(tonumber(i) + 1)
			end)
			return open .. (if inside then "0," else "") .. rest
		end, 1))
	end)
end
second(doc.pieces[1].node, false)
darken()
local shy = assemble()
assert(shy.ok and #shy.findings == 0, "a node outside the scene is not taken for the one inside")
second(doc.pieces[1].node, true)
refused("two meshes with one name", "duplicate_node")
second("BE99999", true)
refused("a mesh that the package does not place", "limit")
studio.files["package.json"] = nil
refused("a missing package", "studio")
studio.files["maps.json"] = string.gsub(maps, "rbxassetid://", "", 1)
refused("a map without an asset id", "studio")
local taken = studio.create("MaterialVariant")
taken.Name = doc.materials[1].variant
taken.Parent = materials
refused("a material name that somebody else uses", "name_taken")
taken:Destroy()

-- Missing maps are named the way maps.json has to name them.
studio.files["maps.json"] = nil
local bare = assemble()
assert(bare.ok, "missing maps are not an error")
assert((codes(bare).maps_missing or 0) > 0, "missing maps are reported")
for _, f in bare.findings do
	for _, row in doc.materials do
		if row.id == f.at then
			assert(string.find(f.message, row.roughness_map, 1, true), "the message names the file")
		end
	end
end

print(`ok {#doc.pieces} pieces, {triangles} triangles, {variants} materials`)
