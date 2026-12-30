-- A stand-in for the part of Roblox Studio that assemble.luau touches. It is strict: a class,
-- property, method or enum item that is not in the published reference is an error, and so is a
-- mesh over the published limits. It proves that the script runs and counts correctly. It does not
-- prove how the result looks; only Studio can.
-- Reference: https://create.roblox.com/docs/reference/engine
local FILES = ... -- file name -> contents

local function set(names)
	local s = {}
	for name in string.gmatch(names, "%S+") do
		s[name] = true
	end
	return s
end

local function enum(name, items)
	local known = set(items)
	return setmetatable({}, {
		__index = function(_, key)
			assert(known[key], `Enum.{name} has no item {key}`)
			return `Enum.{name}.{key}`
		end,
	})
end

local Enum = {
	MeshAttribute = enum("MeshAttribute", "Vertex Face Normal UV Color"),
	Material = enum("Material", "Wood Fabric Metal Slate Marble Plaster Leather Glass Rubber CeramicTiles SmoothPlastic"),
	CollisionFidelity = enum("CollisionFidelity", "Default Hull Box PreciseConvexDecomposition"),
	RenderFidelity = enum("RenderFidelity", "Automatic Precise Performance"),
	NormalId = enum("NormalId", "Top Bottom Back Front Right Left"),
	LightingStyle = enum("LightingStyle", "Realistic Soft"),
}

local function number(x)
	assert(type(x) == "number" and x == x and math.abs(x) < math.huge, "expected a finite number, found " .. tostring(x))
	return x
end

local V3 = {}
V3.__index = function(v, key)
	if key == "Magnitude" then
		return math.sqrt(v.X * v.X + v.Y * v.Y + v.Z * v.Z)
	end
	error("Vector3 has no member " .. key)
end
local function v3(x, y, z)
	return setmetatable({ X = number(x), Y = number(y), Z = number(z), kind = "Vector3" }, V3)
end
V3.__sub = function(a, b)
	return v3(a.X - b.X, a.Y - b.Y, a.Z - b.Z)
end
local Vector3 = { new = v3 }
local Vector2 = {
	new = function(x, y)
		return { X = number(x), Y = number(y), kind = "Vector2" }
	end,
}
local Color3 = {
	new = function(r, g, b)
		for _, x in { r, g, b } do
			assert(number(x) >= 0 and x <= 1.0001, "colour channel out of range: " .. x)
		end
		return { R = r, G = g, B = b, kind = "Color3" }
	end,
}
local CFrame = {
	new = function(p)
		return { Position = p, kind = "CFrame" }
	end,
	lookAt = function(p, target)
		assert((target - p).Magnitude > 0, "lookAt needs two different points")
		return { Position = p, kind = "CFrame" }
	end,
}
local Content = {
	fromUri = function(uri)
		assert(string.match(uri, "^rbxassetid://%d+$"), "not an asset id: " .. tostring(uri))
		return { Uri = uri, kind = "Content" }
	end,
	fromObject = function(object)
		return { Object = object, kind = "Content" }
	end,
}

local BASE = "Name Parent "
local PART = BASE .. "Anchored CanCollide CanQuery CanTouch CastShadow Transparency Size CFrame Position Color Material MaterialVariant "
local LIGHT = BASE .. "Brightness Color Enabled Shadows Range "
local CLASSES = {
	Workspace = set(BASE),
	Model = set(BASE),
	Part = set(PART),
	MeshPart = set(PART .. "RenderFidelity CollisionFidelity MeshContent DoubleSided"),
	PointLight = set(LIGHT),
	SurfaceLight = set(LIGHT .. "Angle Face"),
	MaterialVariant = set(BASE .. "BaseMaterial StudsPerTile MaterialPattern ColorMapContent NormalMapContent RoughnessMapContent MetalnessMapContent EmissiveMaskContent EmissiveStrength EmissiveTint"),
	MaterialService = set(BASE),
	Lighting = set(BASE .. "Ambient OutdoorAmbient Brightness LightingStyle PrioritizeLightingQuality EnvironmentDiffuseScale EnvironmentSpecularScale ExposureCompensation"),
}

-- Properties that a test forbids, as Studio does for a script without the right to them.
local locked = {}

local METHODS = {}
local function create(class)
	assert(CLASSES[class], "unknown class " .. tostring(class))
	local state = { class = class, props = { Name = class }, attributes = {}, children = {} }
	local self = {}
	return setmetatable(self, {
		state = state,
		__index = function(_, key)
			if METHODS[key] then
				return METHODS[key]
			end
			assert(CLASSES[class][key], `{class} has no member {key}`)
			if key == "Position" and state.props.CFrame then
				return state.props.CFrame.Position
			end
			return state.props[key]
		end,
		__newindex = function(_, key, value)
			assert(CLASSES[class][key], `{class} has no property {key}`)
			assert(not locked[key], `The current thread cannot write '{key}'`)
			assert(value ~= nil or key == "Parent", `{class}.{key} was set to nil`)
			if key == "Parent" then
				local before = state.props.Parent
				if before then
					local list = getmetatable(before).state.children
					table.remove(list, table.find(list, self))
				end
				if value then
					table.insert(getmetatable(value).state.children, self)
				end
			end
			if key == "Position" then
				state.props.CFrame = CFrame.new(value)
			end
			state.props[key] = value
		end,
	})
end
local function stateOf(x)
	return getmetatable(x).state
end
function METHODS.FindFirstChild(self, name)
	for _, child in stateOf(self).children do
		if child.Name == name then
			return child
		end
	end
	return nil
end
function METHODS.GetChildren(self)
	return table.clone(stateOf(self).children)
end
function METHODS.SetAttribute(self, name, value)
	stateOf(self).attributes[name] = value
end
function METHODS.GetAttribute(self, name)
	return stateOf(self).attributes[name]
end
function METHODS.Destroy(self)
	self.Parent = nil
end

-- EditableMesh: ids are opaque and typed, as in the engine.
local function editableMesh()
	local ids, points, faces = {}, {}, {}
	local mesh = { corners = {} }
	local wants = { Vertex = "Vector3", Normal = "Vector3", UV = "Vector2", Color = "Color3" }
	local function add(kind, value)
		local id = #ids + 1
		ids[id] = { kind = kind, value = value }
		return id
	end
	function mesh:BatchAdd(attribute, data, alphas)
		local kind = string.match(attribute, "%.(%a+)$")
		local out = table.create(#data)
		if kind == "Color" then
			assert(alphas and #alphas == #data, "colours need as many alphas")
		end
		for i, value in data do
			if kind == "Face" then
				assert(#value == 3, "a face needs three corners")
				for _, id in value do
					assert(ids[id] and ids[id].kind == "Vertex", "a face names something that is not a vertex")
				end
			else
				assert(value.kind == wants[kind], `{kind} takes {wants[kind]}`)
			end
			out[i] = add(kind, value)
			if kind == "Vertex" then
				table.insert(points, value)
			elseif kind == "Face" then
				table.insert(faces, value)
			end
		end
		assert(#points <= 60000 and #faces <= 20000, "the mesh is over the limits of EditableMesh")
		return out
	end
	function mesh:BatchSetFaceAttributes(faceIds, rows)
		assert(#faceIds == #rows, "one row per face")
		local kind = ids[rows[1][1]].kind
		for i, row in rows do
			assert(ids[faceIds[i]].kind == "Face" and #row == 3, "expected a face and three ids")
			for _, id in row do
				assert(ids[id].kind == kind, "ids of different kinds in one call")
			end
		end
		mesh.corners[kind] = #rows
	end
	function mesh:size()
		assert(#faces > 0, "an empty mesh cannot become a MeshPart")
		assert(mesh.corners.Normal == #faces and mesh.corners.UV == #faces and mesh.corners.Color == #faces, "some faces have no normal, UV or colour")
		local lo, hi = { math.huge, math.huge, math.huge }, { -math.huge, -math.huge, -math.huge }
		for _, p in points do
			for a, x in { p.X, p.Y, p.Z } do
				lo[a], hi[a] = math.min(lo[a], x), math.max(hi[a], x)
			end
		end
		return v3(hi[1] - lo[1], hi[2] - lo[2], hi[3] - lo[3]), #faces
	end
	return mesh
end

local function decode(text)
	local at = 1
	local value
	local function skip()
		at = string.find(text, "[^ \t\r\n]", at) or #text + 1
	end
	local function str()
		local out = {}
		at += 1
		while true do
			local from, to = string.find(text, '^[^"\\]+', at)
			if from then
				table.insert(out, string.sub(text, from, to))
				at = to + 1
			end
			local c = string.sub(text, at, at)
			at += 1
			if c == '"' then
				return table.concat(out)
			end
			assert(c == "\\", "unfinished string")
			local e = string.sub(text, at, at)
			at += 1
			if e == "u" then
				table.insert(out, utf8.char(tonumber(string.sub(text, at, at + 3), 16) :: number))
				at += 4
			else
				table.insert(out, ({ n = "\n", t = "\t", r = "\r", b = "\b", f = "\f" })[e] or e)
			end
		end
	end
	local function list(close, one)
		at += 1
		skip()
		if string.sub(text, at, at) == close then
			at += 1
			return
		end
		while true do
			one()
			skip()
			local c = string.sub(text, at, at)
			at += 1
			if c == close then
				return
			end
			assert(c == ",", "expected a comma at " .. at)
			skip()
		end
	end
	function value()
		skip()
		local c = string.sub(text, at, at)
		if c == "{" then
			local out = {}
			list("}", function()
				local key = str()
				skip()
				at += 1
				out[key] = value()
			end)
			return out
		elseif c == "[" then
			local out = {}
			list("]", function()
				table.insert(out, value())
			end)
			return out
		elseif c == '"' then
			return str()
		end
		local from, to = string.find(text, "^[%w%+%-%.]+", at)
		assert(from, "bad JSON at " .. at)
		local word = string.sub(text, from, to)
		at = to + 1
		if word == "true" or word == "false" then
			return word == "true"
		end
		return if word == "null" then nil else assert(tonumber(word), "bad number " .. word)
	end
	return value()
end

local services = {
	HttpService = {
		HttpEnabled = false,
		GetAsync = function(self, url)
			assert(self.HttpEnabled, "Http requests are not enabled")
			local name = string.match(url, "^http://127%.0%.0%.1:8787/(.+)$")
			assert(name, "the script reached for " .. url)
			return FILES[name] or error("HTTP 404 " .. name)
		end,
		JSONDecode = function(_, text)
			return decode(text)
		end,
		JSONEncode = function(_, report)
			return report -- the test reads the table itself
		end,
	},
	AssetService = {
		CreateEditableMesh = editableMesh,
		CreateMeshPartAsync = function(_, content, options)
			assert(content.kind == "Content" and content.Object, "expected Content.fromObject")
			for key in options do
				assert(key == "CollisionFidelity" or key == "RenderFidelity" or key == "FluidFidelity", "unknown option " .. key)
			end
			local part = create("MeshPart")
			local size, faces = content.Object:size()
			part.Size = size
			part:SetAttribute("faces", faces)
			return part
		end,
	},
	MaterialService = create("MaterialService"),
	Lighting = create("Lighting"),
}
-- A new place in Studio starts with these.
for name, value in {
	LightingStyle = "Enum.LightingStyle.Soft",
	PrioritizeLightingQuality = false,
	EnvironmentDiffuseScale = 0.5,
	EnvironmentSpecularScale = 0.5,
	Ambient = Color3.new(0.27, 0.27, 0.27),
	OutdoorAmbient = Color3.new(0.5, 0.5, 0.5),
} do
	services.Lighting[name] = value
end
local workspace = create("Workspace")
local game = {
	GetService = function(_, name)
		return services[name] or error("no service " .. name)
	end,
}

return {
	env = {
		game = game,
		workspace = workspace,
		Instance = { new = create },
		Enum = Enum,
		Vector3 = Vector3,
		Vector2 = Vector2,
		Color3 = Color3,
		CFrame = CFrame,
		Content = Content,
	},
	decode = decode,
	create = create,
	locked = locked,
	files = FILES,
}
