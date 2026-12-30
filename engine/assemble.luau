-- Blood Engine: build one exported package inside Roblox Studio, then check what was built.
-- For agents: serve the package folder on this machine, for example with
-- `python3 -m http.server 8787 --bind 127.0.0.1`, and run this file through the Studio MCP tool
-- `execute_luau` (data model: Edit). It returns one JSON object: ok, findings, measures.
-- Textures need asset ids. Put { "oak_color.png": "rbxassetid://1" } in maps.json beside
-- package.json; the MCP tool `upload_image` returns these ids. Without them the parts still get
-- their shape, colour and base material, and the report says which maps are missing.
local BASE = "http://127.0.0.1:8787/"

local HttpService = game:GetService("HttpService")
local AssetService = game:GetService("AssetService")
local MaterialService = game:GetService("MaterialService")
local Lighting = game:GetService("Lighting")

local report = { ok = true, command = "assemble", scene = "", findings = {}, measures = {} }

local function finding(level, code, at, message)
	if level == "error" then
		report.ok = false
	end
	table.insert(report.findings, { level = level, code = code, at = at, message = message })
end

local function atMost(name, value, limit)
	local ok = value <= limit
	if not ok then
		finding("error", "limit", name, `{name} is {value}, the max is {limit}`)
	end
	table.insert(report.measures, { name = name, value = value, limit = limit, rule = "max", ok = ok })
end

local function fetch(name)
	return HttpService:GetAsync(BASE .. name, true)
end

local function vector(v)
	return Vector3.new(v[1], v[2], v[3])
end

-- glTF stores linear light, Color3 is sRGB.
local function srgb(x)
	return if x <= 0.0031308 then x * 12.92 else 1.055 * x ^ (1 / 2.4) - 0.055
end

local function readGlb(name)
	local bytes = buffer.fromstring(fetch(name))
	assert(buffer.readu32(bytes, 0) == 0x46546C67, name .. " is not a GLB file")
	local size = buffer.readu32(bytes, 12)
	return HttpService:JSONDecode(buffer.readstring(bytes, 20, size)), bytes, 28 + size
end

-- One GLB node becomes one EditableMesh. One vertex keeps one normal, one UV and one colour.
local function buildMesh(gltf, bytes, bin, node)
	local prim = gltf.meshes[node.mesh + 1].primitives[1]
	local function start(accessor)
		local a = gltf.accessors[accessor + 1]
		return bin + gltf.bufferViews[a.bufferView + 1].byteOffset, a
	end
	local p, pa = start(prim.attributes.POSITION)
	local n = start(prim.attributes.NORMAL)
	local t = start(prim.attributes.TEXCOORD_0)
	local c = start(prim.attributes.COLOR_0)
	local f, fa = start(prim.indices)
	local count = pa.count
	local positions, normals = table.create(count), table.create(count)
	local uvs, colors, alphas = table.create(count), table.create(count), table.create(count, 1)
	local f32, u16 = buffer.readf32, buffer.readu16
	for i = 0, count - 1 do
		positions[i + 1] = Vector3.new(f32(bytes, p + i * 12), f32(bytes, p + i * 12 + 4), f32(bytes, p + i * 12 + 8))
		normals[i + 1] = Vector3.new(f32(bytes, n + i * 12), f32(bytes, n + i * 12 + 4), f32(bytes, n + i * 12 + 8))
		uvs[i + 1] = Vector2.new(f32(bytes, t + i * 8), f32(bytes, t + i * 8 + 4))
		colors[i + 1] = Color3.new(
			srgb(u16(bytes, c + i * 8) / 65535),
			srgb(u16(bytes, c + i * 8 + 2) / 65535),
			srgb(u16(bytes, c + i * 8 + 4) / 65535)
		)
	end
	local mesh = AssetService:CreateEditableMesh()
	local vertexIds = mesh:BatchAdd(Enum.MeshAttribute.Vertex, positions)
	local normalIds = mesh:BatchAdd(Enum.MeshAttribute.Normal, normals)
	local uvIds = mesh:BatchAdd(Enum.MeshAttribute.UV, uvs)
	local colorIds = mesh:BatchAdd(Enum.MeshAttribute.Color, colors, alphas)
	local faces, faceNormals, faceUvs, faceColors = {}, {}, {}, {}
	local wide = fa.componentType == 5125
	for i = 0, fa.count - 1, 3 do
		local corner = table.create(3)
		for k = 0, 2 do
			corner[k + 1] = (if wide then buffer.readu32(bytes, f + (i + k) * 4) else u16(bytes, f + (i + k) * 2)) + 1
		end
		local x, y, z = corner[1], corner[2], corner[3]
		table.insert(faces, { vertexIds[x], vertexIds[y], vertexIds[z] })
		table.insert(faceNormals, { normalIds[x], normalIds[y], normalIds[z] })
		table.insert(faceUvs, { uvIds[x], uvIds[y], uvIds[z] })
		table.insert(faceColors, { colorIds[x], colorIds[y], colorIds[z] })
	end
	local faceIds = mesh:BatchAdd(Enum.MeshAttribute.Face, faces)
	mesh:BatchSetFaceAttributes(faceIds, faceNormals)
	mesh:BatchSetFaceAttributes(faceIds, faceUvs)
	mesh:BatchSetFaceAttributes(faceIds, faceColors)
	return mesh, #faceIds
end

local function buildMaterial(row, ids)
	local old = MaterialService:FindFirstChild(row.variant)
	if old and old:GetAttribute("BloodEngine") then
		old:Destroy()
	end
	local variant = Instance.new("MaterialVariant")
	variant.Name = row.variant
	variant.BaseMaterial = Enum.Material[row.base]
	variant.StudsPerTile = row.studs_per_tile
	variant:SetAttribute("BloodEngine", true)
	local missing = 0
	local function map(property, file)
		if file == "" then
			return
		end
		if ids[file] then
			variant[property] = Content.fromUri(ids[file])
		else
			missing += 1
		end
	end
	map("ColorMapContent", row.color_map)
	map("NormalMapContent", row.normal_map)
	map("RoughnessMapContent", row.roughness_map)
	map("MetalnessMapContent", row.metalness_map)
	map("EmissiveMaskContent", row.emissive_map)
	variant.EmissiveStrength = row.emissive_strength
	if missing > 0 then
		finding("warning", "maps_missing", row.id, `{missing} maps have no asset id in maps.json`)
	end
	variant.Parent = MaterialService
end

local function buildLight(row, parent)
	local holder = Instance.new("Part")
	holder.Name = row.id
	holder.Anchored, holder.CanCollide, holder.CanQuery, holder.CanTouch = true, false, false, false
	holder.CastShadow = false
	holder.Transparency = 1
	local light = Instance.new(row.class)
	if row.class == "SurfaceLight" then
		holder.Size = Vector3.new(row.size[1], row.size[2], 0.05)
		holder.CFrame = CFrame.lookAt(vector(row.at), vector(row.target))
		light.Face = Enum.NormalId.Front
		light.Angle = 180
	else
		holder.Size = Vector3.new(0.05, 0.05, 0.05)
		holder.Position = vector(row.at)
	end
	light.Color = Color3.new(row.color[1], row.color[2], row.color[3])
	light.Brightness = row.brightness
	light.Range = row.range
	light.Shadows = true
	light.Parent = holder
	holder.Parent = parent
end

local function run()
	local doc = HttpService:JSONDecode(fetch("package.json"))
	assert(doc.format == "blood.roblox/1", "unknown package format " .. tostring(doc.format))
	report.scene = doc.scene
	local found, text = pcall(fetch, "maps.json")
	local ids = if found then HttpService:JSONDecode(text) else {}

	-- Replace only what an earlier run of this script made.
	local old = workspace:FindFirstChild(doc.scene)
	if old and old:GetAttribute("BloodEngine") then
		old:Destroy()
	end
	local model = Instance.new("Model")
	model.Name = doc.scene
	model:SetAttribute("BloodEngine", true)

	local surfaces = {}
	for _, row in doc.materials do
		surfaces[row.id] = row
		if row.transparency == 0 then
			buildMaterial(row, ids)
		end
	end

	local files, nodes = {}, {}
	for i, name in doc.files do
		local gltf, bytes, bin = readGlb(name)
		files[i] = { gltf = gltf, bytes = bytes, bin = bin }
		for _, node in gltf.nodes do
			nodes[node.name] = { file = files[i], node = node }
		end
	end

	local built, triangles, offCenter, offSize = 0, 0, 0, 0
	for _, row in doc.pieces do
		local hit = nodes[row.node]
		if not hit then
			finding("error", "missing_node", row.node, "the GLB files do not hold this node")
			continue
		end
		local mesh, faces = buildMesh(hit.file.gltf, hit.file.bytes, hit.file.bin, hit.node)
		local part = AssetService:CreateMeshPartAsync(Content.fromObject(mesh), {
			CollisionFidelity = Enum.CollisionFidelity[row.collision],
			RenderFidelity = Enum.RenderFidelity.Precise,
		})
		local surface = surfaces[row.material]
		part.Name = row.node
		part.Anchored = true
		part.CFrame = CFrame.new(vector(row.center))
		part.Color = Color3.new(1, 1, 1)
		part.Material = Enum.Material[surface.base]
		if surface.transparency == 0 then
			part.MaterialVariant = surface.variant
		else
			part.Transparency = surface.transparency
		end
		part:SetAttribute("BloodPart", row.part)
		part.Parent = model
		built += 1
		triangles += faces
		offCenter = math.max(offCenter, (part.Position - vector(row.center)).Magnitude)
		offSize = math.max(offSize, (part.Size - vector(row.size)).Magnitude)
	end
	for _, row in doc.lights do
		buildLight(row, model)
	end
	if doc.set_lighting then
		Lighting.LightingStyle = Enum.LightingStyle.Realistic
		Lighting.PrioritizeLightingQuality = true
		Lighting.EnvironmentDiffuseScale = 1
		Lighting.EnvironmentSpecularScale = 1
		Lighting.Ambient = Color3.new(doc.ambient[1], doc.ambient[2], doc.ambient[3])
		Lighting.OutdoorAmbient = Lighting.Ambient
	end
	model.Parent = workspace

	atMost("missing_pieces", #doc.pieces - built, 0)
	atMost("missing_triangles", math.abs(doc.triangles - triangles), 0)
	atMost("center_error_studs", offCenter, 0.05)
	atMost("size_error_studs", offSize, 0.05)
end

-- A new place forbids HTTP. Allow it for this run and put the setting back.
local allowed = HttpService.HttpEnabled
if not allowed and not pcall(function()
	HttpService.HttpEnabled = true
end) then
	finding("error", "http_off", "HttpService", "allow HTTP requests in the settings of this place, then run again")
end
local ok, message = pcall(run)
if not ok then
	finding("error", "studio", "assemble.luau", tostring(message))
end
if not allowed then
	pcall(function()
		HttpService.HttpEnabled = false
	end)
end
return HttpService:JSONEncode(report)
