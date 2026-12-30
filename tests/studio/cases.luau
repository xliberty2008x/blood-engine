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

-- A model of the same name that somebody else made must survive.
local foreign = studio.create("Model")
foreign.Name = doc.scene .. "_mine"
foreign.Parent = workspace

local first = assemble()
for _, f in first.findings do
	print(f.level, f.code, f.at, f.message)
end
assert(first.ok, "a sound package was refused")
assert(#first.findings == 0, "a sound package with maps gives no findings")
assert(not services:GetService("HttpService").HttpEnabled, "the HTTP setting of the place is put back")
local model = workspace:FindFirstChild(doc.scene)
assert(count(model, "MeshPart") == #doc.pieces, "one MeshPart per piece")
assert(count(model, "Part") == #doc.lights, "one holder per light")
local triangles = 0
for _, part in model:GetChildren() do
	triangles += part:GetAttribute("faces") or 0
end
assert(triangles == doc.triangles, "every triangle arrives")
local variants = #materials:GetChildren()
assert(variants > 0, "the materials arrive")

local second = assemble()
assert(second.ok, "a second run works")
assert(#workspace:GetChildren() == 2, "a second run replaces the model")
assert(#materials:GetChildren() == variants, "a second run replaces the materials")
assert(workspace:FindFirstChild(foreign.Name) == foreign, "other models stay")

local maps = studio.files["maps.json"]
studio.files["maps.json"] = nil
local bare = assemble()
assert(bare.ok, "missing maps are not an error")
assert((codes(bare).maps_missing or 0) > 0, "missing maps are reported")
studio.files["maps.json"] = maps

local sound = studio.files["package.json"]
local node = doc.pieces[1].node
studio.files["package.json"] = string.gsub(sound, node, "BE99999_gone", 1)
local broken = assemble()
assert(not broken.ok and codes(broken).missing_node == 1, "a missing mesh is an error")
studio.files["package.json"] = string.gsub(sound, '"triangles":(%d+)', '"triangles":1', 1)
assert(not assemble().ok, "a wrong triangle count is an error")
studio.files["package.json"] = nil
assert(not assemble().ok, "a missing package is an error")

print(`ok {#doc.pieces} pieces, {triangles} triangles, {variants} materials`)
