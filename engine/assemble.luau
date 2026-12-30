-- Blood Engine: build one exported package inside Roblox Studio, then check what was built.
-- For agents: serve the package folder on this machine, for example with
-- `python3 -m http.server 8787 --bind 127.0.0.1`, and run this file through the Studio MCP tool
-- `execute_luau` (data model: Edit). It returns one JSON object: ok, findings, measures.
-- Nothing in the place changes until the whole scene is built and checked. Then it replaces what
-- an earlier run made for the same scene, and never what somebody else made.
-- Textures need asset ids. Put { "maps/oak_color.png": "rbxassetid://1" } in maps.json beside
-- package.json; the MCP tool `upload_image` returns these ids. Without them the parts still get
-- their shape, colour and base material, and the report names the missing maps.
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
	local variant = Instance.new("MaterialVariant")
	variant.Name = row.variant
	variant.BaseMaterial = Enum.Material[row.base]
	variant.StudsPerTile = row.studs_per_tile
	local missing = {}
	local function map(property, file)
		if file == "" then
			return
		end
		if ids[file] then
			variant[property] = Content.fromUri(ids[file])
		else
			table.insert(missing, file)
		end
	end
	map("ColorMapContent", row.color_map)
	map("NormalMapContent", row.normal_map)
	map("RoughnessMapContent", row.roughness_map)
	map("MetalnessMapContent", row.metalness_map)
	map("EmissiveMaskContent", row.emissive_map)
	variant.EmissiveStrength = row.emissive_strength
	if #missing > 0 then
		finding("warning", "maps_missing", row.id, `maps.json has no asset id for {table.concat(missing, ", ")}`)
	end
	return variant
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

-- What earlier runs made for this scene. The name proves nothing, since anybody may use it.
local function made(parent, scene)
	local out = {}
	for _, child in parent:GetChildren() do
		if child:GetAttribute("BloodEngine") == scene then
			table.insert(out, child)
		end
	end
	return out
end

local function run()
	local doc = HttpService:JSONDecode(fetch("package.json"))
	assert(doc.format == "blood.roblox/1", "unknown package format " .. tostring(doc.format))
	report.scene = doc.scene
	local found, text = pcall(fetch, "maps.json")
	local ids = if found then HttpService:JSONDecode(text) else {}

	local model = Instance.new("Model")
	model.Name = doc.scene
	model:SetAttribute("BloodEngine", doc.scene)

	local surfaces, variants, names = {}, {}, {}
	for _, row in doc.materials do
		surfaces[row.id] = row
		if row.transparency == 0 then
			local variant = buildMaterial(row, ids)
			variant:SetAttribute("BloodEngine", doc.scene)
			table.insert(variants, variant)
			names[row.variant] = true
		end
	end
	for _, other in MaterialService:GetChildren() do
		if names[other.Name] and other:GetAttribute("BloodEngine") ~= doc.scene then
			finding("error", "name_taken", other.Name, "the place has a material with this name that no build of this scene has made, and parts find theirs by name; remove it or rename the scene")
		end
	end

	local files, nodes, held = {}, {}, 0
	for i, name in doc.files do
		local gltf, bytes, bin = readGlb(name)
		files[i] = { gltf = gltf, bytes = bytes, bin = bin }
		for _, index in gltf.scenes[(gltf.scene or 0) + 1].nodes do
			local node = gltf.nodes[index + 1]
			if nodes[node.name] then
				finding("error", "duplicate_node", node.name, "two meshes in the GLB files share this name")
			end
			nodes[node.name] = { file = files[i], node = node }
			held += 1
		end
	end

	local built, triangles, offSize = 0, 0, 0
	for _, row in doc.pieces do
		local hit, surface = nodes[row.node], surfaces[row.material]
		if not hit then
			finding("error", "missing_node", row.node, "the GLB files do not hold this node")
			continue
		elseif hit.placed then
			finding("error", "duplicate_node", row.node, "package.json places this mesh twice, so another one is missing")
			continue
		elseif not surface then
			finding("error", "missing_material", row.node, `package.json describes no material {row.material}`)
			continue
		end
		hit.placed = true
		local mesh, faces = buildMesh(hit.file.gltf, hit.file.bytes, hit.file.bin, hit.node)
		local part = AssetService:CreateMeshPartAsync(Content.fromObject(mesh), {
			CollisionFidelity = Enum.CollisionFidelity.Default,
			RenderFidelity = Enum.RenderFidelity.Precise,
		})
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
		offSize = math.max(offSize, (part.Size - vector(row.size)).Magnitude)
	end
	for _, row in doc.lights do
		buildLight(row, model)
	end
	atMost("missing_pieces", #doc.pieces - built, 0)
	atMost("extra_meshes", held - #doc.pieces, 0)
	atMost("missing_triangles", math.abs(doc.triangles - triangles), 0)
	atMost("size_error_studs", offSize, 0.05)
	if not report.ok then
		return
	end

	-- The new scene is whole. Studio may still refuse a step, so the old one goes last, when
	-- nothing is left that can fail, and a refused step takes back those before it.
	local old, light = { made(workspace, doc.scene), made(MaterialService, doc.scene) }, {}
	local ok, message = pcall(function()
		if doc.set_lighting then
			local ambient = Color3.new(doc.ambient[1], doc.ambient[2], doc.ambient[3])
			for _, row in
				{
					{ "LightingStyle", Enum.LightingStyle.Realistic },
					{ "PrioritizeLightingQuality", true },
					{ "EnvironmentDiffuseScale", 1 },
					{ "EnvironmentSpecularScale", 1 },
					{ "Ambient", ambient },
					{ "OutdoorAmbient", ambient },
				}
			do
				table.insert(light, { row[1], Lighting[row[1]] })
				Lighting[row[1]] = row[2]
			end
		end
		for _, variant in variants do
			variant.Parent = MaterialService
		end
		model.Parent = workspace
	end)
	if not ok then
		for _, row in light do
			pcall(function()
				Lighting[row[1]] = row[2]
			end)
		end
		for _, variant in variants do
			variant:Destroy()
		end
		model:Destroy()
		error(message, 0)
	end
	for _, list in old do
		for _, instance in list do
			instance:Destroy()
		end
	end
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
