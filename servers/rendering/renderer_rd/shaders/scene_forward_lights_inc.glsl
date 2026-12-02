// Functions related to lighting

#extension GL_EXT_control_flow_attributes : require

#include "area_lights_inc.glsl"

// This annotation macro must be placed before any loops that rely on specialization constants as their upper bound.
// Drivers may choose to unroll these loops based on the possible range of the value that can be deduced from the
// spec constant, which can lead to their code generation taking a much longer time than desired.
#ifdef UBERSHADER
// Prefer to not unroll loops on the ubershader to reduce code size as much as possible.
#define SPEC_CONSTANT_LOOP_ANNOTATION [[dont_unroll]]
#else
// Don't make an explicit hint on specialized shaders.
#define SPEC_CONSTANT_LOOP_ANNOTATION
#endif


float D_GGX (in float NdotH, in float alpha)
{
#if 1
    float x = NdotH * alpha;
    float k = alpha / ((1.0 - NdotH * NdotH) + x * x);
    return k * k * (1.0 / M_PI);
#else
	float alpha_sqr = alpha * alpha;
	float denom = NdotH * NdotH * (alpha_sqr - 1.0) + 1.0;
	return alpha_sqr / (M_PI * denom * denom);
#endif
}


#ifdef LIGHT_TRANSMITTANCE_USED
#ifdef SSS_MODE_SKIN
hvec3 SSS_skin(half NdotL, half transmittance_depth, half transmittance_z, half transmittance_boost, hvec4 transmittance_color, hvec3 light_color) {
	half scale = half(8.25) / transmittance_depth;
	half d = scale * abs(transmittance_z);
	float dd = float(-d * d);
	hvec3 profile = hvec3(vec3(0.233, 0.455, 0.649) * exp(dd / 0.0064) +
			vec3(0.1, 0.336, 0.344) * exp(dd / 0.0484) +
			vec3(0.118, 0.198, 0.0) * exp(dd / 0.187) +
			vec3(0.113, 0.007, 0.007) * exp(dd / 0.567) +
			vec3(0.358, 0.004, 0.0) * exp(dd / 1.99) +
			vec3(0.078, 0.0, 0.0) * exp(dd / 7.41));

	return profile * transmittance_color.a * light_color * clamp(transmittance_boost - NdotL, half(0.0), half(1.0)) * half(1.0 / M_PI);
}
#else
hvec3 SSS(half NdotL, half transmittance_depth, half transmittance_z, half transmittance_boost, hvec4 transmittance_color, hvec3 light_color) {
	half scale = half(8.25) / transmittance_depth;
	half d = scale * abs(transmittance_z);
	half dd = -d * d;
	return exp(dd) * transmittance_color.rgb * transmittance_color.a * light_color * clamp(transmittance_boost - NdotL, half(0.0), half(1.0)) * half(1.0 / M_PI);
}
#endif
#endif

// From Earl Hammon, Jr. "PBR Diffuse Lighting for GGX+Smith Microsurfaces" https://www.gdcvault.com/play/1024478/PBR-Diffuse-Lighting-for-GGX
float V_Smith_Lite (float NdotL, float NdotV, float alpha)
{
	return 0.5 / max(0.000001, mix(2.0 * NdotL * NdotV, NdotL + NdotV, alpha));
}

float V_Smith (in float afLdotN, in float afNdotV, in float afAlphaSquare)
{
	return 0.5 / max(0.000001,
			afLdotN * sqrt(afAlphaSquare + ((1.0 - afAlphaSquare) * (afNdotV * afNdotV))) +
			afNdotV * sqrt(afAlphaSquare + ((1.0 - afAlphaSquare) * (afLdotN * afLdotN)))
	);
}

half D_GGX_anisotropic(half cos_theta_m, half alpha_x, half alpha_y, half cos_phi, half sin_phi) {
	half alpha2 = alpha_x * alpha_y;
	vec3 v = vec3(alpha_y * cos_phi, alpha_x * sin_phi, alpha2 * cos_theta_m);
	float v2 = dot(v, v);
	half w2 = half(float(alpha2) / v2);
	return alpha2 * w2 * w2 * half(1.0 / M_PI);
}

half V_Smith_anisotropic(half alpha_x, half alpha_y, half TdotV, half TdotL, half BdotV, half BdotL, half NdotV, half NdotL) {
	half Lambda_V = NdotL * length(hvec3(alpha_x * TdotV, alpha_y * BdotV, NdotV));
	half Lambda_L = NdotV * length(hvec3(alpha_x * TdotL, alpha_y * BdotL, NdotL));
	half v = half(0.5) / (Lambda_V + Lambda_L);
	return saturateHalf(v);
}

half SchlickFresnel(half u) {
	half m = half(1.0) - u;
	half m2 = m * m;
	return m2 * m2 * m; // pow(m,5)
}

/// Calculate dielectric f0 from [0,1] specular factor.
/// See: https://google.github.io/filament/Filament.md.html
float get_dielectric_f0 (float specular)
{
	return 0.16 * specular * specular;
}

half V_Kelemen(half LdotH) {
	// Kelemen 2001, "A Microfacet Based Coupled Specular-Matte BRDF Model with Importance Sampling"
	return saturateHalf(half(0.25) / (LdotH * LdotH + half(1e-4)));
}

vec3 F0toIoR (vec3 f0)
{
    vec3 r = sqrt(f0);
    return (1.0 + r) / (1.0 - r);
}
vec3 IoRtoF0 (vec3 transmittedIor, float incidentIor)
{
	vec3 f0_sqrt = (transmittedIor - incidentIor) / (transmittedIor + incidentIor);
    return f0_sqrt * f0_sqrt;
}

// Approximation of (IoRtoF0(F0toIoR(f0), 1.5)), from Filament.
// This assumes that the clearcoat layer has an IOR of 1.5.
// See: https://github.com/google/filament/blob/837b2715a05f4656d4f524bce50d1b23ff8f84c9/shaders/src/surface_material.fs#L54-L62
vec3 f0_clearcoat_adjust (vec3 f0)
{
	return clamp(f0 * (f0 * (f0 * -0.263008 + 0.941892) + 0.346479) - 0.0285998, 0.0, 1.0);
	//return IoRtoF0(F0toIoR(f0), 1.5);
}


#ifndef USE_LIGHTMAP
float w0(float a) { return (1.0 / 6.0) * (a * (a * (-a + 3.0) - 3.0) + 1.0); }
float w1(float a) { return (1.0 / 6.0) * (a * a * (3.0 * a - 6.0) + 4.0); }
float w2(float a) { return (1.0 / 6.0) * (a * (a * (-3.0 * a + 3.0) + 3.0) + 1.0); }
float w3(float a) { return (1.0 / 6.0) * (a * a * a); }
float g0(float a) { return w0(a) + w1(a); }
float g1(float a) { return w2(a) + w3(a); }
float h0(float a) { return -1.0 + w1(a) / (w0(a) + w1(a)); }
float h1(float a) { return 1.0 + w3(a) / (w2(a) + w3(a)); }
#endif // !USE_LIGHTMAP
vec4 texture2D_bicubic(in texture2D tex, in sampler smp, in vec2 uv, in vec2 tex_size, in float lod)
{
	vec2 pixel_size = vec2(1.0) / tex_size;

	uv = uv * tex_size + vec2(0.5);

	vec2 iuv = floor(uv);
	vec2 fuv = fract(uv);

	float g0x = g0(fuv.x);
	float g1x = g1(fuv.x);
	float h0x = h0(fuv.x);
	float h1x = h1(fuv.x);
	float h0y = h0(fuv.y);
	float h1y = h1(fuv.y);

	vec2 p0 = (vec2(iuv.x + h0x, iuv.y + h0y) - vec2(0.5)) * pixel_size;
	vec2 p1 = (vec2(iuv.x + h1x, iuv.y + h0y) - vec2(0.5)) * pixel_size;
	vec2 p2 = (vec2(iuv.x + h0x, iuv.y + h1y) - vec2(0.5)) * pixel_size;
	vec2 p3 = (vec2(iuv.x + h1x, iuv.y + h1y) - vec2(0.5)) * pixel_size;

	return (g0(fuv.y) * (g0x * textureLod(sampler2D(tex, smp), p0, lod) + g1x * textureLod(sampler2D(tex, smp), p1, lod))) +
	       (g1(fuv.y) * (g0x * textureLod(sampler2D(tex, smp), p2, lod) + g1x * textureLod(sampler2D(tex, smp), p3, lod)));
}
vec4 textureLod_bicubic(in texture2D tex, in sampler smp, in vec2 uv, in vec2 tex_size, in float lod)
{
	int lod_l = int(floor(lod));
	float lod_f = lod - float(lod_l);

	vec2 tex_size_l = vec2(ivec2(tex_size) >> lod_l);
	vec2 tex_size_h = vec2(ivec2(tex_size) >> (lod_l+1));

	return mix(
		texture2D_bicubic(tex, smp, uv, tex_size_l, float(lod_l)),
		texture2D_bicubic(tex, smp, uv, tex_size_h, float(lod_l+1)),
		lod_f
	);
}


float sqr (in float x)	{ return x * x; }
vec2  sqr (in vec2 v)	{ return v * v; }
vec3  sqr (in vec3 v)	{ return v * v; }
vec4  sqr (in vec4 v)	{ return v * v; }
float length2 (in vec2 v)	{ return dot(v, v); }
float length2 (in vec3 v)	{ return dot(v, v); }
float length2 (in vec4 v)	{ return dot(v, v); }


/// Return a vector pointing to the closest point on a sphere, ie. its "representative point".
/// TODO: This formulation seems to have precision issues, should try others.
vec3 get_representative_dir (in vec3 ray_dir, in vec3 to_light_center, in float solid_angle)
{
	vec3 center_to_ray = -to_light_center + ray_dir * max(0.001, dot(to_light_center, ray_dir));
	vec3 closest_point = to_light_center + center_to_ray * clamp(solid_angle * inversesqrt(dot(center_to_ray, center_to_ray)), 0.0, 1.0);
	return normalize(closest_point);
}

/// Return a vector pointing to the closest point on a sphere, ie. its "representative point".
/// This is a modified form that handles cases where `ray_dir` is facing away from the light's center, at a slight cost to accuracy.
vec3 get_representative_dir_spherical (in vec3 ray_dir, in vec3 to_light_center, in float solid_angle)
{
	vec3 center_to_ray = -to_light_center + ray_dir * sqr(dot(to_light_center, ray_dir) * 0.49 + 0.51);
	vec3 closest_point = to_light_center + center_to_ray * clamp(solid_angle * inversesqrt(dot(center_to_ray, center_to_ray)), 0.0, 1.0);
	return normalize(closest_point);
}


void light_compute (
		vec3 N, vec3 gN, vec3 L, vec3 V, float W,
		vec3 light_color, bool is_directional, float diffuse_attenuation, float specular_attenuation,
		vec3 f0, float f90, float roughness, half specular_amount,
#if defined(LIGHT_CODE_USED) || defined(LIGHT_RIM_USED)
		vec3 albedo,
#endif // LIGHT_CODE_USED || LIGHT_RIM_USED
#ifdef LIGHT_CODE_USED
		float metallic,
#endif // LIGHT_CODE_USED
		inout half alpha, vec2 screen_uv, hvec3 energy_compensation, float direct_ao,
#ifdef LIGHT_BACKLIGHT_USED
		hvec3 backlight,
#endif // LIGHT_BACKLIGHT_USED
#ifdef LIGHT_TRANSMITTANCE_USED
		hvec4 transmittance_color, half transmittance_depth,
		half transmittance_boost, half transmittance_z,
#endif // LIGHT_TRANSMITTANCE_USED
#ifdef LIGHT_RIM_USED
		half rim, half rim_tint,
#endif // LIGHT_RIM_USED
#ifdef LIGHT_CLEARCOAT_USED
		half clearcoat, half clearcoat_roughness,
#endif // LIGHT_CLEARCOAT_USED
#ifdef LIGHT_ANISOTROPY_USED
		hvec3 T, hvec3 B, half anisotropy,
#endif // LIGHT_ANISOTROPY_USED
		inout hvec3 diffuse_accum, inout hvec3 specular_accum
	)
{
#ifdef LIGHT_CODE_USED
	// Light is written by the user shader.
	mat4 inv_view_matrix = transpose(
		mat4(scene_data_block.data.inv_view_matrix[0],
			 scene_data_block.data.inv_view_matrix[1],
			 scene_data_block.data.inv_view_matrix[2],
			 vec4(0.0, 0.0, 0.0, 1.0))
	);
	mat4 read_view_matrix = transpose(
		mat4(scene_data_block.data.view_matrix[0],
			 scene_data_block.data.view_matrix[1],
			 scene_data_block.data.view_matrix[2],
			 vec4(0.0, 0.0, 0.0, 1.0))
	);

#ifdef USING_MOBILE_RENDERER
	uint instance_index = draw_call.instance_index;
#else
	uint instance_index = instance_index_interp;
#endif // USING_MOBILE_RENDERER

	mat4 read_model_matrix = transpose(
		mat4(instances.data[instance_index].transform[0],
			 instances.data[instance_index].transform[1],
			 instances.data[instance_index].transform[2],
			 vec4(0.0, 0.0, 0.0, 1.0))
	);

#undef projection_matrix
#define projection_matrix		scene_data_block.data.projection_matrix
#undef inv_projection_matrix
#define inv_projection_matrix	scene_data_block.data.inv_projection_matrix

	vec2 read_viewport_size = scene_data_block.data.viewport_size;

#ifdef LIGHT_BACKLIGHT_USED
	vec3 GD_backlight = vec3(backlight);
#endif // LIGHT_BACKLIGHT_USED
	float GD_roughness = roughness;
	float GD_metallic = metallic;
	vec3 GD_albedo = vec3(albedo);
	float GD_alpha = alpha;
	vec3 GD_normal = vec3(N);
	vec3 GD_light = vec3(L);
	vec3 GD_view = vec3(V);
	float GD_specular_amount = specular_amount;
	vec3 GD_light_color = vec3(light_color);
	float GD_attenuation = diffuse_attenuation;
	vec3 GD_diffuse_light = vec3(0.0);
	vec3 GD_specular_light = vec3(0.0);
	bool is_area = false;
	float area_diffuse = 1.0;
	float area_specular = 1.0;
	vec3 area_diffuse_tex_color = vec3(1.0);
	vec3 area_specular_tex_color = vec3(1.0);


//////////////////////////////////////////////////////////////////////////////
////  USER-SPACE LIGHT() CODE  //////////////////////////////////////////////
	{
#CODE : LIGHT
	}
////  ----------------------  ///////////////////////////////////////////
////////////////////////////////////////////////////////////////////////


	alpha = GD_alpha;
	diffuse_accum += GD_diffuse_light;
	specular_accum += GD_specular_light;

#else  // LIGHT_CODE_USED

	vec3 diffuse_light = vec3(0.0);
#ifndef SPECULAR_DISABLED
	vec3 specular_light = vec3(0.0);
#endif // SPECULAR_DISABLED

	float NdotL = clamp(dot(N, L), -1.0, 1.0);
	float cNdotV = clamp(dot(N, V), MIN_NDOTV, 1.0);

	vec3 H = vec3(0.0);
	float cVdotH = 1.0;
	float cVdotH5 = 1.0;

#ifdef LIGHT_TRANSMITTANCE_USED
#ifdef SSS_MODE_SKIN
	diffuse_light += SSS_skin(NdotL, transmittance_depth, transmittance_z, transmittance_boost, transmittance_color, light_color);
#else
	diffuse_light += SSS(NdotL, transmittance_depth, transmittance_z, transmittance_boost, transmittance_color, light_color);
#endif // SSS_MODE_SKIN
#endif // LIGHT_TRANSMITTANCE_USED

#ifdef LIGHT_RIM_USED
	// Epsilon min to prevent pow(0, 0) singularity which results in undefined behavior.
	half rim_light = pow(max(half(1e-4), half(1.0) - cNdotV), max(half(0.0), (half(1.0) - roughness) * half(16.0)));
	diffuse_light += rim_light * rim * mix(hvec3(1.0), albedo, rim_tint) * light_color;
#endif // LIGHT_RIM_USED

	// Short-circuit the attenuation branch on directional lights.
	if (is_directional || diffuse_attenuation > HALF_FLT_MIN)
	{
		float cNdotL = max(0.0, NdotL);
#if defined(DIFFUSE_BURLEY) || defined(SPECULAR_SCHLICK_GGX) || defined(LIGHT_CLEARCOAT_USED)
		H = normalize(V + L);
		cVdotH = clamp(dot(V, H), 0.0, 1.0);
		cVdotH5 = SchlickFresnel(cVdotH);
#endif // DIFFUSE_BURLEY || SPECULAR_SCHLICK_GGX || LIGHT_CLEARCOAT_USED

		float cc_attenuation = 1.0;
#if defined(LIGHT_CLEARCOAT_USED) && !defined(SPECULAR_DISABLED)
		// Clearcoat ignores normal_map, use vertex normal instead
		float ccNdotL = clamp(dot(gN, L), 0.0, 1.0);
		float ccNdotH = clamp(dot(gN, H), MIN_NDOTH, 1.0);

		float ccD = D_GGX(ccNdotH, clearcoat_roughness);
		float ccV = V_Kelemen(cVdotH);
		float ccF = mix(0.04, 1.0, cVdotH5) * clearcoat;
		cc_attenuation = 1.0 - ccF;
		float cc_specular = ccD * ccV * ccF * ccNdotL;
		specular_light += cc_specular * light_color * specular_attenuation * specular_amount;
#endif // LIGHT_CLEARCOAT_USED && !SPECULAR_DISABLED

		// Diffuse //
		{
			float diffuse = 1.0;
			if (W > 0.0)
			{
				// Get diffuse Representative Point vector.
				vec3 dL = get_representative_dir_spherical(N, L, W);
				H = normalize(V + dL);

				NdotL = clamp(dot(N, dL), -1.0, 1.0);
				cNdotL = max(0.0, NdotL);
				cVdotH = clamp(dot(V, H), 0.0, 1.0);

				// Solid angle horizon term, accounts for parts of the light's surface that cannot illuminate the current shading point.
				float gNdotL = clamp(dot(gN, dL), 0.0, 1.0);
				diffuse *= gNdotL / max(gNdotL, cNdotL + min(1.0, W*W));
			}
#if defined(DIFFUSE_LAMBERT_WRAP)
			// Energy conserving lambert wrap shader.
			// https://web.archive.org/web/20210228210901/http://blog.stevemcauley.com/2011/12/03/energy-conserving-wrapped-diffuse/
			half op_roughness = half(1.0) + roughness;
			diffuse *= max(half(0.0), (NdotL + roughness) / (op_roughness * op_roughness));
#elif defined(DIFFUSE_TOON)
			diffuse = smoothstep(-roughness, max(roughness, 0.01), NdotL);
#elif defined(DIFFUSE_BURLEY)
			half FD90_minus_1 = 2.0 * cVdotH * cVdotH * roughness - 0.5;
			half FdV = 1.0 + FD90_minus_1 * SchlickFresnel(cNdotV);
			half FdL = 1.0 + FD90_minus_1 * SchlickFresnel(cNdotL);
			diffuse *= cNdotL * FdV * FdL;
#else  // DIFFUSE_LAMBERT
			diffuse *= cNdotL;
#endif // DIFFUSE_MODE
			diffuse_light += light_color * diffuse * diffuse_attenuation * cc_attenuation * (1.0 / M_PI);

#ifdef LIGHT_BACKLIGHT_USED
			diffuse_light += light_color * (1.0 - cNdotL) * backlight * diffuse_attenuation * cc_attenuation * (1.0 / M_PI);
#endif // LIGHT_BACKLIGHT_USED
		}

		// Specular //
#ifndef SPECULAR_DISABLED
		if (f90 > 0.0)
		{
			if (W > 0.0)
			{
				// Get specular Representative Point vector.
				vec3 R = reflect(-V, N);
				L = get_representative_dir(R, L, W);
				H = normalize(V + L);
				
				// Area specular normalization term.
				// This is separate from normalizing the light's total energy, and must always be used.
				float alpha_ggx = roughness * roughness;
				float alpha_prime = alpha_ggx + min(1.0, W) * 0.333;
				specular_amount *= sqr(alpha_ggx / alpha_prime);
				//float alpha_sqr_ggx = alpha_ggx * alpha_ggx;
				//specular_amount *= alpha_sqr_ggx / (alpha_sqr_ggx + min(1.0, W*W) * 0.25);
				
				NdotL = clamp(dot(N, L), -1.0, 1.0);
				cNdotL = max(0.0, NdotL);
				cVdotH = clamp(dot(V, H), 0.0, 1.0);
				cVdotH5 = SchlickFresnel(cVdotH);

				// Solid angle horizon term, accounts for parts of the light's surface that cannot illuminate the current shading point.
				float gNdotL = clamp(dot(gN, L), 0.0, 1.0);
				specular_amount *= gNdotL / max(gNdotL, cNdotL + min(1.0, W*W));
			}
#ifdef SPECULAR_TOON
			hvec3 R = reflect(L, N);
			half RdotV = dot(-R, V);
			half mid = 1.0 - roughness; mid *= mid;
			half intensity = smoothstep(mid - roughness * half(0.5), mid + roughness * half(0.5), RdotV) * mid;
			diffuse_light += light_color * intensity * diffuse_attenuation * specular_amount;  // Toon shading writes to diffuse_accum, so specularity is affected by diffuse color.
#else  // SPECULAR_SCHLICK_GGX
			float cNdotH = clamp(dot(N, H), MIN_NDOTH, 1.0);
			float alpha_ggx = roughness * roughness;

#ifdef LIGHT_ANISOTROPY_USED
			half aspect = sqrt(half(1.0) - abs(anisotropy) * half(0.9));
			half ax = alpha_ggx / aspect;
			half ay = alpha_ggx * aspect;
			if (anisotropy < 0.0)
			{
				float atemp = ax;
				ax = ay;
				ay = atemp;
			}
			half XdotH = dot(T, H);
			half YdotH = dot(B, H);
			half D = D_GGX_anisotropic(cNdotH, ax, ay, XdotH, YdotH);
			half V = V_Smith_anisotropic(ax, ay, dot(T, V), dot(T, L), dot(B, V), dot(B, L), cNdotV, cNdotL);
#else  // LIGHT_ANISOTROPY_USED
			float D = D_GGX(cNdotH, alpha_ggx);
			float V = V_Smith_Lite(cNdotL, cNdotV, alpha_ggx);
			//float V = V_Smith(cNdotL, cNdotV, alpha_ggx * alpha_ggx);
			//float V = 0.25 / max(cNdotL * cNdotV, 0.0001);
#endif // LIGHT_ANISOTROPY_USED
			hvec3 F = f0 + (f90 - f0) * cVdotH5;
			hvec3 specular = energy_compensation * cNdotL * D * F * V;
			specular_light += light_color * specular * specular_attenuation * cc_attenuation * specular_amount;
#endif // SPECULAR_MODE
		}
		specular_accum += specular_light * direct_ao;
#endif // !SPECULAR_DISABLED
		diffuse_accum += diffuse_light * direct_ao;

#ifdef USE_SHADOW_TO_OPACITY
		alpha = min(alpha, clamp(half(1.0 - diffuse_attenuation), half(0.0), half(1.0)));
#endif // USE_SHADOW_TO_OPACITY
	}
#endif // LIGHT_CODE_USED
}


#ifndef SHADOWS_DISABLED
#include "hash_inc.glsl"
#include "quad_inc.glsl"

/// Sample directional light shadows with Percentage-Closer filtering.
float get_shadows_directional_pcf (
		texture2D shadow, vec2 shadow_pixel_size, vec4 pos, float taa_frame_count)
{
	// If only one sample is taken, take it from the center.
	if (sc_directional_soft_shadow_samples() == 0)
		return textureProj(sampler2DShadow(shadow, shadow_sampler), vec4(pos.xy, pos.z, 1.0));

	mat2 disk_rotation;
	{
		float r = hash_interleaved_r2(gl_FragCoord.xy, taa_frame_count * 5.588238) * 2.0 * M_PI;
		float sr = sin(r), cr = cos(r);
		disk_rotation = mat2(vec2(cr, -sr), vec2(sr, cr));
	}
	float avg = 0.0;

	SPEC_CONSTANT_LOOP_ANNOTATION
	for (uint i = 0; i < sc_directional_soft_shadow_samples(); i++)
	{
		avg += textureProj(sampler2DShadow(shadow, shadow_sampler),
				vec4(pos.xy + shadow_pixel_size * (disk_rotation * scene_data_block.data.directional_soft_shadow_kernel[i].xy), pos.z, 1.0));
	}
	return avg * (1.0 / float(sc_directional_soft_shadow_samples()));
}

/// Sample directional light shadows with Percentage-Closer Soft Shadow filtering.
float get_shadows_directional_pcss (
		texture2D shadow, vec3 pos, vec2 tex_scale, float taa_frame_count)
{
	mat2 disk_rotation;
	{
		float r = hash_interleaved_r2(gl_FragCoord.xy, taa_frame_count * 5.588238) * 2.0 * M_PI;
		float sr = sin(r), cr = cos(r);
		disk_rotation = mat2(vec2(cr, -sr), vec2(sr, cr));
	}

	// Blocker Search //
	float blocker_count = 0.0, blocker_dist = 0.0;

	SPEC_CONSTANT_LOOP_ANNOTATION
	for (uint i = 0; i < sc_directional_penumbra_shadow_samples(); i++)
	{
		vec2 suv = pos.xy + (disk_rotation * scene_data_block.data.directional_soft_shadow_kernel[i].zw) * tex_scale;
		vec4 ds = textureGather(sampler2D(shadow, SAMPLER_LINEAR_CLAMP), suv, 0);

		// Test all four bilinear samples separately.
		for (int t = 0; t < 4; t++)
		{
			float d = ds[t];
			if (d > pos.z)
			{
				blocker_dist += d;
				blocker_count += 1.0;
			}
		}
	}
	blocker_dist = quad_sum(blocker_dist);
	blocker_count = quad_sum(blocker_count);

	// Penumbra Gather //
	if (blocker_count > 0.0)
	{
		blocker_dist /= blocker_count;

		float penumbra = (blocker_dist - pos.z) / (1.0 - blocker_dist);
		penumbra *= inversesqrt(penumbra * penumbra + 1.0);  // Soft-clamp penumbra estimate so filter scale never exceeds search scale.
		tex_scale *= penumbra;
		float s = 0.0;

		SPEC_CONSTANT_LOOP_ANNOTATION
		for (uint i = 0; i < sc_directional_penumbra_shadow_samples(); i++)
		{
			vec2 suv = pos.xy + (disk_rotation * scene_data_block.data.directional_soft_shadow_kernel[i].zw) * tex_scale;
			s += textureProj(sampler2DShadow(shadow, shadow_sampler), vec4(suv, pos.z, 1.0));
		}

		return s / float(sc_directional_penumbra_shadow_samples());
	}
	else
		return 1.0;
}

/// Sample spot light shadows with Percentage-Closer filtering.
float get_shadows_spot_pcf (
		texture2D shadow, vec2 shadow_pixel_size, vec3 pos, in vec4 bounds, float taa_frame_count)
{
	// If only one sample is taken, take it from the center.
	if (sc_soft_shadow_samples() == 0)
		return textureProj(sampler2DShadow(shadow, shadow_sampler), vec4(pos.xy, pos.z, 1.0));

	mat2 disk_rotation;
	{
		float r = hash_interleaved_r2(gl_FragCoord.xy, taa_frame_count * 5.588238) * 2.0 * M_PI;
		float sr = sin(r), cr = cos(r);
		disk_rotation = mat2(vec2(cr, -sr), vec2(sr, cr));
	}
	float avg = 0.0;

	SPEC_CONSTANT_LOOP_ANNOTATION
	for (uint i = 0; i < sc_soft_shadow_samples(); i++)
	{
		avg += textureProj(sampler2DShadow(shadow, shadow_sampler), vec4(
				clamp(pos.xy + shadow_pixel_size * (disk_rotation * scene_data_block.data.soft_shadow_kernel[i].xy), bounds.xy, bounds.zw),
				pos.z, 1.0));
	}
	return avg * (1.0 / float(sc_soft_shadow_samples()));
}

/// Sample omni light shadows with Percentage-Closer filtering.
float get_shadows_omni_pcf (
		texture2D shadow, float blur_scale, vec2 coord, vec4 uv_rect, vec2 flip_offset, float depth, float taa_frame_count)
{
	// If only one sample is taken, take it from the center.
	if (sc_soft_shadow_samples() == 0)
	{
		vec2 pos = coord * 0.5 + 0.5;
		pos = uv_rect.xy + pos * uv_rect.zw;
		return half(textureProj(sampler2DShadow(shadow, shadow_sampler), vec4(pos, depth, 1.0)));
	}

	mat2 disk_rotation;
	{
		float r = hash_interleaved_r2(gl_FragCoord.xy, taa_frame_count * 5.588238) * 2.0 * M_PI;
		float sr = sin(r), cr = cos(r);
		disk_rotation = mat2(vec2(cr, -sr), vec2(sr, cr));
	}

	vec2 offset_scale = blur_scale * 2.0 * scene_data_block.data.shadow_atlas_pixel_size / uv_rect.zw;
	float avg = 0.0;

	SPEC_CONSTANT_LOOP_ANNOTATION
	for (uint i = 0; i < sc_soft_shadow_samples(); i++)
	{
		vec2 offset = offset_scale * (disk_rotation * scene_data_block.data.soft_shadow_kernel[i].xy);
		vec2 sample_coord = coord + offset;

		float sample_coord_length_squared = dot(sample_coord, sample_coord);
		bool do_flip = sample_coord_length_squared > 1.0;

		if (do_flip)
		{
			float len_rcp = inversesqrt(sample_coord_length_squared);
			sample_coord = sample_coord * (2.0 * len_rcp - 1.0);
		}

		sample_coord = (sample_coord * 0.5 + 0.5) * uv_rect.zw + uv_rect.xy;
		if (do_flip)
			sample_coord += flip_offset;

		avg += textureProj(sampler2DShadow(shadow, shadow_sampler), vec4(sample_coord, depth, 1.0));
	}
	return avg * (1.0 / float(sc_soft_shadow_samples()));
}
#endif // SHADOWS_DISABLED


float get_omni_attenuation (float distance, float inv_range, float decay)
{
	float nd = distance * inv_range;
	nd *= nd;
	nd *= nd; // nd^4
	nd = max(1.0 - nd, 0.0);
	nd *= nd; // nd^2
	return half(nd * pow(max(distance, 0.0001), -decay));
}

/// Calculate attenuation factor for diffuse and specular components, with spherical area light handling.
void get_distance_attenuation (
		in float distance, in float inv_range, in float area, in float decay,
		out float diffuse_attenuation, out float specular_attenuation)
{
	float linear_distance = clamp(distance * inv_range, 0.0, 1.0);
	float falloff = sqr(1.0 - sqr(sqr(linear_distance)));  // Frostbite range falloff.
	
	if (area < 0.001)
		diffuse_attenuation = specular_attenuation = pow(distance, -decay) * falloff;
	else
	{
		float distance2 = distance * distance; float area2 = area * area;
#if 1
		// Common ad-hoc sphere light attenuation, with power curve.
		// NOTE: This formula is normally energy-conserving, but to support `decay` power we scale the result back up
		//       then re-apply normalization by scaling `energy` on the CPU side.
		float attenuation2 = (1.0 + area2 * 0.5) / (distance2 + area2 * 0.5);
#else
		// From "Point Light Attenuation Without Singularity" by Cem Yuksel
		// ( http://www.cemyuksel.com/research/pointlightattenuation/pointlightattenuation.pdf )
		float attenuation2 = (1.0 + area2) / (distance2 + area2 + distance * sqrt(distance2 + area2));
#endif
		diffuse_attenuation = specular_attenuation = pow(attenuation2, decay * 0.5) * falloff;

		// Experimental specular correction term. Reflected light may need to attenuate starting at the sphere surface to look correct,
		// so this factors out the `1.0 / (distance2 + area2)` and replaces it with `1.0 / sqr((distance - area) + 1.0)`
		// while leaving the `decay` power modification intact.
		//float sphere_distance = max(0.0001, distance - area);
		//specular_attenuation /= sqr(sphere_distance + 1.0) * attenuation2;
	}
}


void light_process_omni (
		uint idx, vec3 vertex, vec3 eye_vec, vec3 normal, vec3 vertex_normal,
		vec3 vertex_ddx, vec3 vertex_ddy,
		vec3 f0, float f90, half roughness,
		float taa_frame_count,
#if defined(LIGHT_CODE_USED) || defined(LIGHT_RIM_USED)
		vec3 albedo,
#endif // LIGHT_CODE_USED || LIGHT_RIM_USED
#ifdef LIGHT_CODE_USED
		float metallic,
#endif // LIGHT_CODE_USED
		inout half alpha,
		vec2 screen_uv, hvec3 energy_compensation, float direct_ao,
#ifdef LIGHT_BACKLIGHT_USED
		hvec3 backlight,
#endif // LIGHT_BACKLIGHT_USED
#ifdef LIGHT_TRANSMITTANCE_USED
		hvec4 transmittance_color, half transmittance_depth, half transmittance_boost,
#endif // LIGHT_TRANSMITTANCE_USED
#ifdef LIGHT_RIM_USED
		half rim, half rim_tint,
#endif // LIGHT_RIM_USED
#ifdef LIGHT_CLEARCOAT_USED
		half clearcoat, half clearcoat_roughness,
#endif // LIGHT_CLEARCOAT_USED
#ifdef LIGHT_ANISOTROPY_USED
		hvec3 tangent, hvec3 bitangent, half anisotropy,
#endif // LIGHT_ANISOTROPY_USED
		inout hvec3 diffuse_accum, inout hvec3 specular_accum
	)
{
	const LightData light_data = omni_lights.data[idx];

	// Get direction and distance to light.
	vec3 light_dir = light_data.position - vertex;
	float light_len = max(0.000001, dot(light_dir, light_dir));
	float light_len_rcp = inversesqrt(light_len);
	light_dir *= light_len_rcp; light_len *= light_len_rcp;

	if (light_len * light_data.inv_radius >= 1.0)
		return;  // Outside of influence radius, clip.

	// Get spherical distance attenuation.
	float area_radius = light_data.size;
	float diffuse_attenuation, specular_attenuation;
	get_distance_attenuation(
			light_len, light_data.inv_radius, area_radius, light_data.attenuation,
			diffuse_attenuation, specular_attenuation);
	area_radius *= light_len_rcp;

	// Omni Light Shadows //
	float shadow = 1.0;
#ifndef SHADOWS_DISABLED
	if (light_data.shadow_opacity > 0.001)
	{
		vec2 texel_size = scene_data_block.data.shadow_atlas_pixel_size;
		vec4 base_uv_rect = light_data.atlas_rect + vec4(texel_size, texel_size * -2.0);

		vec2 flip_offset = light_data.direction.xy;  // direction.xy stores the offset between dual-paraboloid regions.

		vec3 local_vert = (light_data.light_matrix * vec4(vertex, 1.0)).xyz;
		float shadow_len = length(local_vert); //need to remember shadow len from here
		vec3 shadow_dir = normalize(local_vert);

		vec3 local_normal = normalize(mat3(light_data.light_matrix) * vec3(normal));
		vec3 normal_bias = local_normal * light_data.shadow_normal_bias * (1.0 - abs(dot(local_normal, shadow_dir)));

		if (sc_use_light_soft_shadows() && light_data.soft_shadow_size > 0.0)
		{
			// Contact-hardening PCSS //
			mat2 disk_rotation;
			{
				float r = hash_interleaved_r2(gl_FragCoord.xy, taa_frame_count * 5.588238) * 2.0 * M_PI;
				float sr = sin(r), cr = cos(r);
				disk_rotation = mat2(vec2(cr, -sr), vec2(sr, cr));
			}

			float far_clip = 1.0 / light_data.inv_radius;
			float near_clip = 1.0 / light_data.near_clip_rcp;

			vec3 basis_normal = shadow_dir;
			vec3 v0 = abs(basis_normal.z) < 0.99 ? vec3(0.0, 0.0, 1.0) : vec3(0.0, 1.0, 0.0);
			vec3 tangent = normalize(cross(v0, basis_normal));
			vec3 bitangent = cross(tangent, basis_normal);
			float z_norm = 1.0 - shadow_len * light_data.inv_radius;

			float search_scale = light_data.soft_shadow_size * light_data.soft_shadow_scale;
			tangent *= search_scale; bitangent *= search_scale;

			// Blocker Search //
			float blocker_count = 0.0, blocker_dist = 0.0;

			SPEC_CONSTANT_LOOP_ANNOTATION
			for (uint i = 0; i < sc_penumbra_shadow_samples(); i++)
			{
				vec2 disk = disk_rotation * scene_data_block.data.soft_shadow_kernel[i].zw;

				vec3 pos = normalize(local_vert + tangent * disk.x + bitangent * disk.y);
				pos = normalize(pos + normal_bias);

				vec4 uv_rect = base_uv_rect;
				if (pos.z >= 0.0)
					uv_rect.xy += flip_offset;

				pos.z = 1.0 + abs(pos.z);
				pos.xy = (pos.xy * (0.5 / pos.z) + 0.5) * uv_rect.zw + uv_rect.xy;
				vec4 ds = textureGather(sampler2D(shadow_atlas, SAMPLER_LINEAR_CLAMP), pos.xy, 0);

				// Test all four bilinear samples separately.
				for (int t = 0; t < 4; t++)
				{
					float d = ds[t];
					if (d > (z_norm + light_data.inv_radius * light_data.shadow_bias))
					{
						blocker_dist += d;
						blocker_count += 1.0;
					}
				}
			}
			blocker_dist = quad_sum(blocker_dist);
			blocker_count = quad_sum(blocker_count);

			// Penumbra Gather //
			if (blocker_count > 0.0)
			{
				blocker_dist /= blocker_count;

				float penumbra = (blocker_dist - z_norm) / (1.0 - blocker_dist);
				penumbra *= inversesqrt(penumbra * penumbra + 1.0);  // Soft-clamp penumbra estimate so filter scale never exceeds search scale.
				tangent *= penumbra; bitangent *= penumbra;

				z_norm += light_data.inv_radius * light_data.shadow_bias;
				shadow = 0.0;

				SPEC_CONSTANT_LOOP_ANNOTATION
				for (uint i = 0; i < sc_penumbra_shadow_samples(); i++)
				{
					vec2 disk = disk_rotation * scene_data_block.data.soft_shadow_kernel[i].zw;
					vec3 pos = normalize(local_vert + tangent * disk.x + bitangent * disk.y);
					pos = normalize(pos + normal_bias);

					vec4 uv_rect = base_uv_rect;
					if (pos.z >= 0.0)
						uv_rect.xy += flip_offset;

					pos.z = 1.0 + abs(pos.z);
					pos.xy = (pos.xy * (0.5 / pos.z) + 0.5) * uv_rect.zw + uv_rect.xy;

					shadow += textureProj(sampler2DShadow(shadow_atlas, shadow_sampler), vec4(pos.xy, z_norm, 1.0));
				}
				shadow *= 1.0 / sc_penumbra_shadow_samples();
			}
		}
		else
		{
			// Standard PCF Shadows //
			vec4 uv_rect = base_uv_rect;

			vec3 shadow_sample = normalize(shadow_dir + normal_bias);
			if (shadow_sample.z >= 0.0)
			{
				uv_rect.xy += flip_offset;
				flip_offset *= -1.0;
			}
			shadow_sample.z = 1.0 / (1.0 + abs(shadow_sample.z));
			vec2 pos = shadow_sample.xy * shadow_sample.z;

			float depth = shadow_len - light_data.shadow_bias;
			depth = 1.0 - depth * light_data.inv_radius;
			
			shadow = get_shadows_omni_pcf(shadow_atlas, light_data.soft_shadow_scale * shadow_sample.z, pos, uv_rect, flip_offset, depth, taa_frame_count);
		}
		shadow = mix(1.0, shadow, light_data.shadow_opacity);
	}
	quad_smooth(shadow);  // Apply quad-gradient smoothing.

#endif // !SHADOWS_DISABLED

#ifdef LIGHT_TRANSMITTANCE_USED
	half transmittance_z = transmittance_depth; //no transmittance by default
	transmittance_color.a *= diffuse_attenuation;
#ifndef SHADOWS_DISABLED
	if (light_data.shadow_opacity > 0.001) {
		// Redo shadowmapping, but shrink the model a bit to avoid artifacts.
		vec2 texel_size = scene_data_block.data.shadow_atlas_pixel_size;
		vec4 uv_rect = light_data.atlas_rect;
		uv_rect.xy += texel_size;
		uv_rect.zw -= texel_size * 2.0;

		// Omni lights use direction.xy to store the offset between the two paraboloid regions.
		vec2 flip_offset = light_data.direction.xy;

		vec3 local_vert = (light_data.light_matrix * vec4(vertex - normal * light_data.transmittance_bias, 1.0)).xyz;

		float shadow_len = length(local_vert); //need to remember shadow len from here
		vec3 shadow_sample = normalize(local_vert);

		if (shadow_sample.z >= 0.0) {
			uv_rect.xy += flip_offset;
			flip_offset *= -1.0;
		}

		shadow_sample.z = 1.0 + abs(shadow_sample.z);
		vec2 pos = shadow_sample.xy / shadow_sample.z;
		float depth = shadow_len * light_data.inv_radius;
		depth = 1.0 - depth;

		pos = pos * 0.5 + 0.5;
		pos = uv_rect.xy + pos * uv_rect.zw;
		float shadow_z = textureLod(sampler2D(shadow_atlas, SAMPLER_LINEAR_CLAMP), pos, 0.0).r;
		transmittance_z = half((depth - shadow_z) / light_data.inv_radius);
	}
#endif // !SHADOWS_DISABLED
#endif // LIGHT_TRANSMITTANCE_USED

	// Projector Texture //
	vec3 color = light_data.color;
	if (sc_use_light_projector() && light_data.projector_rect != vec4(0.0))
	{
		vec3 local_v = (light_data.light_matrix * vec4(vertex, 1.0)).xyz;
		local_v = normalize(local_v);

		vec4 atlas_rect = light_data.projector_rect;
		if (local_v.z >= 0.0)
			atlas_rect.y += atlas_rect.w;
		
		local_v.z = 1.0 + abs(local_v.z);
		local_v.xy = local_v.xy * (0.5 / local_v.z) + 0.5;

		vec2 proj_uv = local_v.xy * atlas_rect.zw;

		// Clamp the uv coordinates to prevent bleeding from neighboring decals.
		vec2 texel_size = 1.0 / vec2(textureSize(sampler2D(decal_atlas_srgb, light_projector_sampler), 0));
		proj_uv = clamp(proj_uv, texel_size * 0.5, atlas_rect.zw - texel_size * 0.5);

		if (sc_projector_use_mipmaps())
		{
			vec2 proj_uv_ddx, proj_uv_ddy;
			{
				vec3 local_v_ddx = (light_data.light_matrix * vec4(vertex + vertex_ddx, 1.0)).xyz;
				local_v_ddx = normalize(local_v_ddx);

				if (local_v_ddx.z >= 0.0)
					local_v_ddx.z += 1.0;
				else
					local_v_ddx.z = 1.0 - local_v_ddx.z;
				local_v_ddx.xy = local_v_ddx.xy * (0.5 / local_v_ddx.z) + 0.5;

				proj_uv_ddx = local_v_ddx.xy * atlas_rect.zw - proj_uv;

				vec3 local_v_ddy = (light_data.light_matrix * vec4(vertex + vertex_ddy, 1.0)).xyz;
				local_v_ddy = normalize(local_v_ddy);

				if (local_v_ddy.z >= 0.0)
					local_v_ddy.z += 1.0;
				else
					local_v_ddy.z = 1.0 - local_v_ddy.z;
				local_v_ddy.xy = local_v_ddy.xy * (0.5 / local_v_ddy.z) + 0.5;

				proj_uv_ddy = local_v_ddy.xy * atlas_rect.zw - proj_uv;
			}
			vec4 proj = textureGrad(sampler2D(decal_atlas_srgb, light_projector_sampler), proj_uv + atlas_rect.xy, proj_uv_ddx, proj_uv_ddy);
			color *= proj.rgb * proj.a;
		}
		else
		{
			vec4 proj = textureLod(sampler2D(decal_atlas_srgb, light_projector_sampler), proj_uv + atlas_rect.xy, 0.0);
			color *= proj.rgb * proj.a;
		}
	}

	light_compute(
			normal, vertex_normal, light_dir, eye_vec, area_radius,
			color, false, diffuse_attenuation * shadow, specular_attenuation,
			f0, f90, roughness, light_data.specular_amount,
#if defined(LIGHT_CODE_USED) || defined(LIGHT_RIM_USED)
			albedo,
#endif // LIGHT_CODE_USED || LIGHT_RIM_USED
#ifdef LIGHT_CODE_USED
			metallic,
#endif // LIGHT_CODE_USED
			alpha, screen_uv, energy_compensation, direct_ao,
#ifdef LIGHT_BACKLIGHT_USED
			backlight,
#endif // LIGHT_BACKLIGHT_USED
#ifdef LIGHT_TRANSMITTANCE_USED
			transmittance_color, transmittance_depth,
			transmittance_boost, transmittance_z,
#endif // LIGHT_TRANSMITTANCE_USED
#ifdef LIGHT_RIM_USED
			rim * diffuse_attenuation, rim_tint,
#endif // LIGHT_RIM_USED
#ifdef LIGHT_CLEARCOAT_USED
			clearcoat, clearcoat_roughness,
#endif // LIGHT_CLEARCOAT_USED
#ifdef LIGHT_ANISOTROPY_USED
			tangent, bitangent, anisotropy,
#endif // LIGHT_ANISOTROPY_USED
			diffuse_accum, specular_accum
	);
}


void light_process_spot (
		uint idx, vec3 vertex, vec3 eye_vec, vec3 normal, vec3 vertex_normal,
		vec3 vertex_ddx, vec3 vertex_ddy,
		vec3 f0, float f90, half roughness,
		float taa_frame_count,
#if defined(LIGHT_CODE_USED) || defined(LIGHT_RIM_USED)
		vec3 albedo,
#endif // LIGHT_CODE_USED || LIGHT_RIM_USED
#ifdef LIGHT_CODE_USED
		float metallic,
#endif // LIGHT_CODE_USED
		inout half alpha,
		vec2 screen_uv, hvec3 energy_compensation, float direct_ao,
#ifdef LIGHT_BACKLIGHT_USED
		hvec3 backlight,
#endif // LIGHT_BACKLIGHT_USED
#ifdef LIGHT_TRANSMITTANCE_USED
		hvec4 transmittance_color, half transmittance_depth, half transmittance_boost,
#endif // LIGHT_TRANSMITTANCE_USED
#ifdef LIGHT_RIM_USED
		half rim, half rim_tint,
#endif // LIGHT_RIM_USED
#ifdef LIGHT_CLEARCOAT_USED
		half clearcoat, half clearcoat_roughness,
#endif // LIGHT_CLEARCOAT_USED
#ifdef LIGHT_ANISOTROPY_USED
		hvec3 tangent, hvec3 bitangent, half anisotropy,
#endif // LIGHT_ANISOTROPY_USED
		inout hvec3 diffuse_accum, inout hvec3 specular_accum
	)
{
	const LightData light_data = spot_lights.data[idx];

	// Project shading point into light space.
	vec4 light_vertex = (light_data.light_matrix * vec4(vertex, 1.0));
	light_vertex.xyz /= light_vertex.w;

	if (any(lessThan(light_vertex.xyz, vec3(0.0))) || any(greaterThan(light_vertex.xyz, vec3(1.0))))
		return;  // Outside of projected bounds, clip.

	// Get direction and distance to light.
	vec3 light_dir = light_data.position - vertex;
	float light_len = max(0.000001, dot(light_dir, light_dir));
	float light_len_rcp = inversesqrt(light_len);
	light_dir *= light_len_rcp; light_len *= light_len_rcp;

	// Spherical distance attenuation.
	float area_radius = light_data.size;
	float diffuse_attenuation, specular_attenuation;
	get_distance_attenuation(
			light_len, light_data.inv_radius, area_radius, light_data.attenuation,
			diffuse_attenuation, specular_attenuation);
	area_radius *= light_len_rcp;

	// Smoothly fade attenuation to 0 at near_clip over a distance of near_clip*2
	float clip_fade = 1.0 - clamp(((abs(light_vertex.w) * light_data.near_clip_rcp) - 1.0) * 0.5, 0.0, 1.0);
	clip_fade *= clip_fade; clip_fade *= clip_fade;
	clip_fade = 1.0 - clip_fade; clip_fade *= clip_fade;
	diffuse_attenuation *= clip_fade; specular_attenuation *= clip_fade;

	// Projector Texture //
	vec3 color = light_data.color;
	if (sc_use_light_projector() && light_data.projector_rect != vec4(0.0))
	{
		vec2 proj_uv = light_vertex.xy * light_data.projector_rect.zw;
		if (sc_projector_use_mipmaps())
		{
			// Get gradients for projected UVs, this covers both trilinear and anisotropic cases.
			vec4 splane_ddx = light_data.light_matrix * vec4(vertex + vertex_ddx, 1.0);
			splane_ddx.xy /= splane_ddx.w;
			vec2 proj_uv_ddx = splane_ddx.xy * light_data.projector_rect.zw - proj_uv;

			vec4 splane_ddy = light_data.light_matrix * vec4(vertex + vertex_ddy, 1.0);
			splane_ddy.xy /= splane_ddy.w;
			vec2 proj_uv_ddy = splane_ddy.xy * light_data.projector_rect.zw - proj_uv;

			// Projectors with distance blur use bicubic filtering and thus can't make use of anisotropic filtering.
			if (light_data.projector_blur_scale > 0.0)
			{
				// Base mip level calculated with avg() instead of max() derivatives to avoid over-blurring.
				float proj_uv_base_mip = min(light_data.cone_attenuation, (length2(proj_uv_ddx * scene_data_block.data.decal_atlas_size) + length2(proj_uv_ddy * scene_data_block.data.decal_atlas_size)) * 0.5);
				float proj_uv_blur_mip = clamp(light_len * light_data.projector_blur_scale, 0.0, 1.0);
				proj_uv_blur_mip = proj_uv_blur_mip * proj_uv_blur_mip * light_data.cone_attenuation + 1.0;
				proj_uv_base_mip = max(proj_uv_base_mip, proj_uv_blur_mip);
				proj_uv_base_mip = 0.5 * log2(max(1.0, proj_uv_base_mip));

				vec4 proj = textureLod_bicubic(decal_atlas_srgb, light_projector_sampler, proj_uv + light_data.projector_rect.xy, scene_data_block.data.decal_atlas_size, proj_uv_base_mip);
				color *= proj.rgb * proj.a;
			}
			else
			{
				vec4 proj = textureGrad(sampler2D(decal_atlas_srgb, light_projector_sampler), proj_uv + light_data.projector_rect.xy, proj_uv_ddx, proj_uv_ddy);
				color *= proj.rgb * proj.a;
			}
		}
		else
		{
			vec4 proj = textureLod(sampler2D(decal_atlas_srgb, light_projector_sampler), proj_uv + light_data.projector_rect.xy, 0.0);
			color *= proj.rgb * proj.a;
		}
	}
	else
	{
		// Smooth cone falloff, provides adjustable sharpness while preventing discontinuities.
		float spot = min(1.0, length2(light_vertex.xy * vec2(2.0) - vec2(1.0)));
		spot = sqr(1.0 - pow(spot, light_data.cone_attenuation));
		diffuse_attenuation *= spot; specular_attenuation *= spot;
	}

	// Spot Light Shadows //
	float shadow = 1.0;
#ifndef SHADOWS_DISABLED
	if (diffuse_attenuation > HALF_FLT_MIN && light_data.shadow_opacity > 0.001)
	{
		vec3 normal_bias = normal * (light_len * light_data.shadow_normal_bias * (1.0 - abs(dot(normal, light_dir))));
		vec4 v = vec4(vertex + normal_bias, 1.0);

		vec4 splane = (light_data.light_matrix * v);
		splane.z += light_data.shadow_bias;
		splane.xyz /= splane.w;

		// Shrink bounds by one pixel to prevent bleeding due to bilinear filtering.
		vec4 uv_bounds = vec4(
				light_data.atlas_rect.xy + scene_data_block.data.shadow_atlas_pixel_size.xy,
				(light_data.atlas_rect.xy + light_data.atlas_rect.zw) - scene_data_block.data.shadow_atlas_pixel_size.xy
		);

		if (sc_use_light_soft_shadows() && light_data.soft_shadow_size > 0.0)
		{
			// Contact-hardening PCSS //
			mat2 disk_rotation;
			{
				float r = hash_interleaved_r2(gl_FragCoord.xy, taa_frame_count * 5.588238) * 2.0 * M_PI;
				float sr = sin(r), cr = cos(r);
				disk_rotation = mat2(vec2(cr, -sr), vec2(sr, cr));
			}

			float far_clip = 1.0 / light_data.inv_radius;
			float near_clip = 1.0 / light_data.near_clip_rcp;

			vec2 shadow_uv = splane.xy * light_data.atlas_rect.zw + light_data.atlas_rect.xy;

			float search_scale = (light_data.soft_shadow_size / light_vertex.w);
			search_scale /= search_scale * 4.0 + 1.0;  // Max search scale is 25% of projected UV bounds.

			// Blocker Search //
			float blocker_count = 0.0, blocker_dist = 0.0;

			SPEC_CONSTANT_LOOP_ANNOTATION
			for (uint i = 0; i < sc_penumbra_shadow_samples(); i++)
			{
				vec2 suv = clamp(
						shadow_uv + (disk_rotation * scene_data_block.data.soft_shadow_kernel[i].zw)
									* (search_scale * light_data.atlas_rect.zw + scene_data_block.data.shadow_atlas_pixel_size),
						uv_bounds.xy, uv_bounds.zw);
				
				// Test all four bilinear samples separately.
				vec4 ds = textureGather(sampler2D(shadow_atlas, SAMPLER_LINEAR_CLAMP), suv, 0);
				for (int t = 0; t < 4; t++)
				{
					float d = ds[t];
					if (d > splane.z)
					{
						blocker_dist += far_clip * near_clip / (far_clip - (1.0 - d) * (far_clip - near_clip));  // Linearize shadowmap depth.
						blocker_count += 1.0;
					}
				}
			}
			blocker_dist = quad_sum(blocker_dist);
			blocker_count = quad_sum(blocker_count);

			// Penumbra Gather //
			if (blocker_count > 0.0)
			{
				blocker_dist /= blocker_count;

				float penumbra = (splane.w - blocker_dist) / blocker_dist;
				penumbra *= inversesqrt(penumbra * penumbra + 1.0);  // Soft-clamp penumbra estimate so filter scale never exceeds search scale.
				float filter_scale = search_scale * penumbra;
				shadow = 0.0;

				SPEC_CONSTANT_LOOP_ANNOTATION
				for (uint i = 0; i < sc_penumbra_shadow_samples(); i++)
				{
					vec2 suv = clamp(
							shadow_uv + (disk_rotation * scene_data_block.data.soft_shadow_kernel[i].zw)
										* (filter_scale * light_data.atlas_rect.zw + scene_data_block.data.shadow_atlas_pixel_size * light_data.soft_shadow_scale),
							uv_bounds.xy, uv_bounds.zw);
					shadow += textureProj(sampler2DShadow(shadow_atlas, shadow_sampler), vec4(suv, splane.z, 1.0));
				}
				shadow *= 1.0 / float(sc_penumbra_shadow_samples());
			}
		}
		else
		{
			// Standard PCF Shadows //
			vec3 shadow_uv = vec3(splane.xy * light_data.atlas_rect.zw + light_data.atlas_rect.xy, splane.z);
			shadow = get_shadows_spot_pcf(
					shadow_atlas, light_data.soft_shadow_scale * scene_data_block.data.shadow_atlas_pixel_size,
					shadow_uv, uv_bounds, taa_frame_count);
		}
		shadow = mix(1.0, shadow, light_data.shadow_opacity);
	}
	quad_smooth(shadow);  // Apply quad-gradient smoothing.

#endif // !SHADOWS_DISABLED

#ifdef LIGHT_TRANSMITTANCE_USED
	half transmittance_z = transmittance_depth;
	transmittance_color.a *= diffuse_attenuation;
#ifndef SHADOWS_DISABLED
	if (light_data.shadow_opacity > 0.001) {
		vec4 splane = (light_data.light_matrix * vec4(vertex - vec3(normal) * light_data.transmittance_bias, 1.0));
		splane /= splane.w;

		vec3 shadow_uv = vec3(splane.xy * light_data.atlas_rect.zw + light_data.atlas_rect.xy, splane.z);
		float shadow_z = textureLod(sampler2D(shadow_atlas, SAMPLER_LINEAR_CLAMP), shadow_uv.xy, 0.0).r;

		shadow_z = shadow_z * 2.0 - 1.0;
		float z_far = 1.0 / light_data.inv_radius;
		float z_near = 0.01;
		shadow_z = 2.0 * z_near * z_far / (z_far + z_near - shadow_z * (z_far - z_near));

		//distance to light plane
		float z = dot(light_data.direction, -light_dir) * light_len;
		transmittance_z = half(z - shadow_z);
	}
#endif // !SHADOWS_DISABLED
#endif // LIGHT_TRANSMITTANCE_USED

	light_compute(
			normal, vertex_normal, light_dir, eye_vec, area_radius,
			color, false, diffuse_attenuation * shadow, specular_attenuation,
			f0, f90, roughness, light_data.specular_amount,
#if defined(LIGHT_CODE_USED) || defined(LIGHT_RIM_USED)
			albedo,
#endif // LIGHT_CODE_USED || LIGHT_RIM_USED
#ifdef LIGHT_CODE_USED
			metallic,
#endif // LIGHT_CODE_USED
			alpha, screen_uv, energy_compensation, direct_ao,
#ifdef LIGHT_BACKLIGHT_USED
			backlight,
#endif // LIGHT_BACKLIGHT_USED
#ifdef LIGHT_TRANSMITTANCE_USED
			transmittance_color, transmittance_depth,
			transmittance_boost, transmittance_z,
#endif // LIGHT_TRANSMITTANCE_USED
#ifdef LIGHT_RIM_USED
			rim * diffuse_attenuation, rim_tint,
#endif // LIGHT_RIM_USED
#ifdef LIGHT_CLEARCOAT_USED
			clearcoat, clearcoat_roughness,
#endif // LIGHT_CLEARCOAT_USED
#ifdef LIGHT_ANISOTROPY_USED
			tangent, bitangent, anisotropy,
#endif // LIGHT_ANISOTROPY_USED
			diffuse_accum, specular_accum
	);
}


// implementation of area lights with Linearly Transformed Cosines (LTC): https://eheitzresearch.wordpress.com/415-2/
void light_process_area (
		uint idx, vec3 vertex, hvec3 eye_vec, hvec3 normal,
		vec3 vertex_ddx, vec3 vertex_ddy,
		vec3 f0, float f90, half roughness,
		float taa_frame_count,
#if (defined(LIGHT_CODE_USED) && defined(AREA_LIGHT_CODE_USED)) || defined(LIGHT_RIM_USED)
		vec3 albedo,
#endif // (LIGHT_CODE_USED && AREA_LIGHT_CODE_USED) || LIGHT_RIM_USED
#if defined(LIGHT_CODE_USED) && defined(AREA_LIGHT_CODE_USED)
		float metallic,
#endif // LIGHT_CODE_USED && AREA_LIGHT_CODE_USED
		inout half alpha,
		vec2 screen_uv, hvec3 energy_compensation, float direct_ao,
#ifdef LIGHT_BACKLIGHT_USED
		hvec3 backlight,
#endif
#ifdef LIGHT_TRANSMITTANCE_USED
		hvec4 transmittance_color,
		half transmittance_depth,
		half transmittance_boost,
#endif
#ifdef LIGHT_RIM_USED
		half rim, half rim_tint,
#endif
#ifdef LIGHT_CLEARCOAT_USED
		half clearcoat, half clearcoat_roughness, hvec3 vertex_normal,
#endif
#ifdef LIGHT_ANISOTROPY_USED
		hvec3 tangent, hvec3 bitangent, half anisotropy,
#endif
		inout hvec3 diffuse_accum, inout hvec3 specular_accum
	)
{
	half EPSILON = half(1e-7);
	hvec3 area_width = hvec3(area_lights.data[idx].area_width);
	hvec3 area_height = hvec3(area_lights.data[idx].area_height);

	if (dot(area_width, area_width) < EPSILON || dot(area_height, area_height) < EPSILON) { // area is 0
		return;
	}

	if (dot(area_lights.data[idx].direction, vertex - area_lights.data[idx].position) <= 0) {
		return; // vertex is behind light
	}

	half a_len = length(area_width);
	half b_len = length(area_height);
	half a_half_len = a_len / half(2.0);
	half b_half_len = b_len / half(2.0);
	hvec3 light_center = hvec3(area_lights.data[idx].position);
	hvec3 light_to_vert = hvec3(vertex) - light_center;
	hvec3 area_a_dir = normalize(area_width);
	hvec3 area_b_dir = normalize(area_height);
	hvec3 area_direction = hvec3(area_lights.data[idx].direction);
	hvec3 pos_local_to_light = hvec3(dot(light_to_vert, area_a_dir), dot(light_to_vert, area_b_dir), dot(light_to_vert, -area_direction));

	hvec3 closest_point_local_to_light = hvec3(clamp(pos_local_to_light.x, -a_half_len, a_half_len), clamp(pos_local_to_light.y, -b_half_len, b_half_len), 0);
	half dist = length(closest_point_local_to_light - pos_local_to_light);

	half light_length = max(half(0.0), dist);
	half light_attenuation_raw = get_omni_attenuation(float(light_length), area_lights.data[idx].inv_radius, area_lights.data[idx].attenuation);
	half light_attenuation_ltc = light_attenuation_raw * half(light_length * light_length); // solid angle already decreases by inverse square, so attenuation power is 2.0 by default -> subtract 2.0
	half shadow = half(1.0);

#ifndef SHADOWS_DISABLED
	// Area light shadow.
	if (light_attenuation_raw > HALF_FLT_MIN && area_lights.data[idx].shadow_opacity > 0.001) {
		// there is a shadowmap
		vec2 texel_size = scene_data_block.data.shadow_atlas_pixel_size;
		vec4 base_uv_rect = area_lights.data[idx].atlas_rect;
		base_uv_rect.xy += texel_size;
		base_uv_rect.zw -= texel_size * 2.0;

		vec3 local_vert = (area_lights.data[idx].light_matrix * vec4(vertex, 1.0)).xyz;

		float shadow_len = length(local_vert); //need to remember shadow len from here
		vec3 shadow_dir = normalize(local_vert);

		vec3 local_normal = normalize(mat3(area_lights.data[idx].light_matrix) * vec3(normal));
		vec3 normal_bias = local_normal * area_lights.data[idx].shadow_normal_bias * (1.0 - abs(dot(local_normal, shadow_dir)));

		float inv_center_range = area_lights.data[idx].cone_attenuation;

		if (sc_use_light_soft_shadows() && area_lights.data[idx].soft_shadow_size > 0.0) {
			//soft shadow

			//find blocker

			float blocker_count = 0.0;
			float blocker_dist = 0.0;

			mat2 disk_rotation;
			{
				float r = hash_interleaved_gradient(gl_FragCoord.xy + vec2(taa_frame_count * 5.588238)) * 2.0 * M_PI;
				float sr = sin(r);
				float cr = cos(r);
				disk_rotation = mat2(vec2(cr, -sr), vec2(sr, cr));
			}

			vec3 basis_normal = shadow_dir;
			vec3 v0 = abs(basis_normal.z) < 0.999 ? vec3(0.0, 0.0, 1.0) : vec3(0.0, 1.0, 0.0);
			vec3 tangent = normalize(cross(v0, basis_normal));
			vec3 bitangent = normalize(cross(tangent, basis_normal));
			float z_norm = 1.0 - shadow_len * inv_center_range;

			tangent *= area_lights.data[idx].soft_shadow_size * area_lights.data[idx].soft_shadow_scale;
			bitangent *= area_lights.data[idx].soft_shadow_size * area_lights.data[idx].soft_shadow_scale;

			SPEC_CONSTANT_LOOP_ANNOTATION
			for (uint i = 0; i < sc_penumbra_shadow_samples(); i++) {
				vec2 disk = disk_rotation * scene_data_block.data.soft_shadow_kernel[i].zw;

				vec3 pos = local_vert + tangent * disk.x + bitangent * disk.y;

				pos = normalize(pos);

				vec4 uv_rect = base_uv_rect;

				pos.z = 1.0 + abs(pos.z);
				pos.xy /= pos.z;

				pos.xy = pos.xy * 0.5 + 0.5;
				pos.xy = uv_rect.xy + pos.xy * uv_rect.zw;

				float d = textureLod(sampler2D(shadow_atlas, SAMPLER_LINEAR_CLAMP), pos.xy, 0.0).r;
				if (d > z_norm) {
					blocker_dist += d;
					blocker_count += 1.0;
				}
			}

			if (blocker_count > 0.0) {
				//blockers found, do soft shadow
				blocker_dist /= blocker_count;
				float penumbra = (-z_norm + blocker_dist) / (1.0 - blocker_dist);
				tangent *= penumbra;
				bitangent *= penumbra;

				z_norm += inv_center_range * area_lights.data[idx].shadow_bias;

				shadow = half(0.0);

				SPEC_CONSTANT_LOOP_ANNOTATION
				for (uint i = 0; i < sc_penumbra_shadow_samples(); i++) {
					vec2 disk = disk_rotation * scene_data_block.data.soft_shadow_kernel[i].zw;
					vec3 pos = local_vert + tangent * disk.x + bitangent * disk.y;

					pos = normalize(pos);
					pos = normalize(pos + normal_bias);

					vec4 uv_rect = base_uv_rect;

					pos.z = 1.0 + abs(pos.z);
					pos.xy /= pos.z;

					pos.xy = pos.xy * 0.5 + 0.5;
					pos.xy = uv_rect.xy + pos.xy * uv_rect.zw;
					shadow += half(textureProj(sampler2DShadow(shadow_atlas, shadow_sampler), vec4(pos.xy, z_norm, 1.0)));
				}

				shadow /= half(sc_penumbra_shadow_samples());
				shadow = mix(half(1.0), shadow, half(area_lights.data[idx].shadow_opacity));

			} else {
				//no blockers found, so no shadow
				shadow = half(1.0);
			}
		} else {
			vec4 uv_rect = base_uv_rect;

			vec3 shadow_sample = normalize(shadow_dir + normal_bias);

			shadow_sample.z = 1.0 + abs(shadow_sample.z);
			vec2 pos = shadow_sample.xy / shadow_sample.z;
			float depth = shadow_len - area_lights.data[idx].shadow_bias;
			depth *= inv_center_range;
			depth = 1.0 - depth;
			shadow = mix(half(1.0), get_shadows_omni_pcf(shadow_atlas, area_lights.data[idx].soft_shadow_scale / shadow_sample.z, pos, uv_rect, vec2(0), depth, taa_frame_count), half(area_lights.data[idx].shadow_opacity));
		}
	}
#endif
	light_attenuation_ltc = light_attenuation_ltc * shadow;
	half light_attenuation = light_attenuation_raw * shadow;
	hvec3 color = hvec3(area_lights.data[idx].color);
	float max_mipmap = area_lights.data[idx].cone_angle;

	vec3 points[4];
	hvec3 h_area_width = area_width / half(2.0);
	hvec3 h_area_height = area_height / half(2.0);
	points[0] = area_lights.data[idx].position - h_area_width - h_area_height - vertex;
	points[1] = area_lights.data[idx].position + h_area_width - h_area_height - vertex;
	points[2] = area_lights.data[idx].position + h_area_width + h_area_height - vertex;
	points[3] = area_lights.data[idx].position - h_area_width + h_area_height - vertex;

	float ltc_diffuse = 0.0;
	vec3 ltc_diffuse_tex_color = vec3(1.0);
	float ltc_specular = 0.0;
	vec3 ltc_specular_tex_color = vec3(1.0);
	vec2 ltc_fresnel = vec2(0.0);
	hvec3 fresnel_color = hvec3(0.0);
	ltc_evaluate(vec3(normal), vec3(eye_vec), mat3(1), points, area_lights.data[idx].projector_rect, max_mipmap, area_light_atlas, SAMPLER_LINEAR_WITH_MIPMAPS_CLAMP, ltc_diffuse, ltc_diffuse_tex_color);

#if !defined(SPECULAR_DISABLED) || (defined(LIGHT_CODE_USED) && defined(AREA_LIGHT_CODE_USED))
	ltc_evaluate_specular(vec3(normal), vec3(eye_vec), roughness, points, area_lights.data[idx].projector_rect, max_mipmap, area_light_atlas, SAMPLER_LINEAR_WITH_MIPMAPS_CLAMP, ltc_lut1, ltc_lut2, ltc_specular, ltc_fresnel, ltc_specular_tex_color);
	fresnel_color = f0 * max(half(ltc_fresnel.x), half(0.0)) + (f90 - f0) * max(half(ltc_fresnel.y), half(0.0));
#endif

#if defined(LIGHT_CODE_USED) && defined(AREA_LIGHT_CODE_USED)
	// Light is written by the user shader.
	mat4 inv_view_matrix = transpose(mat4(scene_data_block.data.inv_view_matrix[0],
			scene_data_block.data.inv_view_matrix[1],
			scene_data_block.data.inv_view_matrix[2],
			vec4(0.0, 0.0, 0.0, 1.0)));
	mat4 read_view_matrix = transpose(mat4(scene_data_block.data.view_matrix[0],
			scene_data_block.data.view_matrix[1],
			scene_data_block.data.view_matrix[2],
			vec4(0.0, 0.0, 0.0, 1.0)));

#ifdef USING_MOBILE_RENDERER
	uint instance_index = draw_call.instance_index;
#else
	uint instance_index = instance_index_interp;
#endif

	mat4 read_model_matrix = transpose(mat4(instances.data[instance_index].transform[0],
			instances.data[instance_index].transform[1],
			instances.data[instance_index].transform[2],
			vec4(0.0, 0.0, 0.0, 1.0)));

#undef projection_matrix
#define projection_matrix scene_data_block.data.projection_matrix
#undef inv_projection_matrix
#define inv_projection_matrix scene_data_block.data.inv_projection_matrix

	vec2 read_viewport_size = scene_data_block.data.viewport_size;

#ifdef LIGHT_BACKLIGHT_USED
	vec3 GD_backlight = vec3(backlight);
#endif
	float GD_roughness = float(roughness);
	float GD_metallic = float(metallic);
	vec3 GD_albedo = vec3(albedo);
	float GD_alpha = float(alpha);
	vec3 GD_normal = vec3(normal);
	vec3 GD_light = (light_center - vertex) / light_length;
	vec3 GD_view = vec3(eye_vec);
	float GD_specular_amount = float(area_lights.data[idx].specular_amount);
	vec3 GD_light_color = vec3(color);
	float GD_attenuation = float(light_attenuation_ltc);
	vec3 GD_diffuse_light = vec3(0.0);
	vec3 GD_specular_light = vec3(0.0);
	bool is_directional = false;
	bool is_area = true;
	vec3 area_diffuse = ltc_diffuse * ltc_diffuse_tex_color;
	vec3 area_specular = ltc_specular * vec3(fresnel_color) * ltc_specular_tex_color;


//////////////////////////////////////////////////////////////////////////////
////  USER-SPACE LIGHT() CODE  //////////////////////////////////////////////
	{
#CODE : LIGHT
	}
////  ----------------------  ///////////////////////////////////////////
////////////////////////////////////////////////////////////////////////


	alpha = GD_alpha;
	diffuse_accum += GD_diffuse_light * direct_ao;
	specular_accum += GD_specular_light * direct_ao;

#else

	vec3 diffuse_light = vec3(0.0);
#ifndef SPECULAR_DISABLED
	vec3 specular_light = vec3(0.0);
#endif // SPECULAR_DISABLED

	half specular_amount = half(area_lights.data[idx].specular_amount);
	half area = a_len * b_len;
	half cc_attenuation = half(1.0);

#if defined(LIGHT_TRANSMITTANCE_USED) || defined(LIGHT_BACKLIGHT_USED) || defined(LIGHT_RIM_USED) || defined(DIFFUSE_TOON)
	hvec3 isotropic_light_color = hvec3(1.0); // independent of normal
	if (area_lights.data[idx].projector_rect != vec4(0.0)) {
		half lod = dist / sqrt(area);
		lod = log(half(2048.0) * lod) / log(half(3.0));

		hvec2 uv = (closest_point_local_to_light.xy + hvec2(a_half_len, b_half_len)) / hvec2(a_len, b_len);
		isotropic_light_color = hvec3(fetch_ltc_lod(vec2(hvec2(1.0) - uv), area_lights.data[idx].projector_rect, float(lod), max_mipmap, area_light_atlas, SAMPLER_LINEAR_WITH_MIPMAPS_CLAMP));
	}
#endif
#ifdef LIGHT_TRANSMITTANCE_USED
	{
		half transmittance_z = transmittance_depth;
		transmittance_color.a *= light_attenuation_raw; // not including shadows or ltc falloff
#ifndef SHADOWS_DISABLED
		if (area_lights.data[idx].shadow_opacity > 0.001) {
			// Redo shadowmapping, but shrink the model a bit to avoid artifacts.
			vec2 texel_size = scene_data_block.data.shadow_atlas_pixel_size;
			vec4 uv_rect = area_lights.data[idx].atlas_rect;
			uv_rect.xy += texel_size;
			uv_rect.zw -= texel_size * 2.0;
			vec3 local_vert = (area_lights.data[idx].light_matrix * vec4(vertex - vec3(normal) * area_lights.data[idx].transmittance_bias, 1.0)).xyz;

			float shadow_len = length(local_vert); //need to remember shadow len from here
			vec3 shadow_sample = normalize(local_vert);

			shadow_sample.z = 1.0 + abs(shadow_sample.z);
			vec2 pos = shadow_sample.xy / shadow_sample.z;
			float inv_center_range = area_lights.data[idx].cone_attenuation;
			float depth = shadow_len * inv_center_range;
			depth = 1.0 - depth;

			pos = pos * 0.5 + 0.5;
			pos = uv_rect.xy + pos * uv_rect.zw;
			float shadow_z = textureLod(sampler2D(shadow_atlas, SAMPLER_LINEAR_CLAMP), pos, 0.0).r;
			transmittance_z = half((depth - shadow_z) / inv_center_range);
		}
#endif
		// transmission can't use ltc_diffuse_tex_color, because for backface pixels texture would have to be sampled for opposite normal direction.
#ifdef SSS_MODE_SKIN
		diffuse_light += SSS_skin(half(ltc_diffuse), transmittance_depth, transmittance_z, transmittance_boost, transmittance_color, color * isotropic_light_color * area);
#else
		diffuse_light += SSS(half(ltc_diffuse), transmittance_depth, transmittance_z, transmittance_boost, transmittance_color, color * isotropic_light_color * area);
#endif
	}
#endif //LIGHT_TRANSMITTANCE_USED

#if defined(LIGHT_BACKLIGHT_USED) || defined(LIGHT_RIM_USED) || defined(DIFFUSE_TOON) || defined(SPECULAR_TOON)
	float solid_angle = quad_solid_angle(points);
#endif

#if defined(LIGHT_CLEARCOAT_USED)
	vec3 cc_specular_tex_color = vec3(1.0);
	float cc_specular_ltc = 0.0;
	vec2 cc_fresnel;
	ltc_evaluate_specular(vec3(vertex_normal), vec3(eye_vec), sqrt(clearcoat_roughness), points, area_lights.data[idx].projector_rect, max_mipmap, area_light_atlas, SAMPLER_LINEAR_WITH_MIPMAPS_CLAMP, ltc_lut1, ltc_lut2, cc_specular_ltc, cc_fresnel, cc_specular_tex_color);
	half Fr = (half(0.04) * max(half(cc_fresnel.x), half(0.0)) + half(1.0 - 0.04) * max(half(cc_fresnel.y), half(0.0))) * clearcoat;
	cc_attenuation = half(1.0) - Fr;
	specular_light += half(cc_specular_ltc) * hvec3(cc_specular_tex_color) * Fr * color * light_attenuation_ltc * specular_amount;
#endif // LIGHT_CLEARCOAT_USED

	{
#if defined(DIFFUSE_TOON)
		float backface_ltc_diffuse = 0.0;
		vec3 backface_ltc_tex_color_discard = vec3(1.0);
		ltc_evaluate(vec3(-normal), vec3(eye_vec), mat3(1), points, vec4(0.0), max_mipmap, area_light_atlas, SAMPLER_LINEAR_WITH_MIPMAPS_CLAMP, backface_ltc_diffuse, backface_ltc_tex_color_discard);
		half NdotL = half((ltc_diffuse - backface_ltc_diffuse) / (max(solid_angle, 0.001) / M_PI));
		half diffuse = smoothstep(-roughness, max(roughness, half(0.01)), NdotL) * half(1.0 / M_PI);
		diffuse_light += diffuse * isotropic_light_color * color * area * light_attenuation * cc_attenuation;
#else
		diffuse_light += half(ltc_diffuse) * hvec3(ltc_diffuse_tex_color) * color * light_attenuation_ltc * cc_attenuation;
#endif // DIFFUSE_TOON

#if defined(LIGHT_BACKLIGHT_USED)
		// backlight can't use ltc_diffuse_tex_color, because for backface pixels texture would have to sampled for opposite normal direction.
		diffuse_light += color * max(half(solid_angle / M_PI) - half(ltc_diffuse), half(0.0)) * backlight * isotropic_light_color * light_attenuation_ltc;
#endif
	}

#if defined(LIGHT_RIM_USED) // same as for point lights
	half cNdotV = max(dot(normal, eye_vec), MIN_NDOTV);
	half rim_light = pow(max(half(1e-4), half(1.0) - cNdotV), max(half(0.0), (half(1.0) - roughness) * half(16.0)));
	diffuse_light += rim_light * rim * mix(hvec3(1.0), albedo, rim_tint) * isotropic_light_color * color * half(solid_angle) * light_attenuation_ltc;
#endif

#if defined(SPECULAR_TOON)
	// If ltc_specular turns out to be not similar enough to RdotV, since its based on GGX, toon shading would need its own lookup-table.
	half mid = half(1.0) - roughness;
	mid *= mid;

	half RdotV = half(ltc_specular / (max(solid_angle, 0.001) / (M_PI)));
	half intensity = smoothstep(mid - roughness * half(0.5), mid + roughness * half(0.5), RdotV) * mid; // should we use specular tex color here?? or diffuse? or white?
	diffuse_light += intensity * hvec3(ltc_specular_tex_color) * color * area * light_attenuation * specular_amount; // write to diffuse_accum, as in toon shading you generally want no reflection
#elif defined(SPECULAR_DISABLED)
	// do nothing
#else
	hvec3 spec = half(ltc_specular) * hvec3(ltc_specular_tex_color) * color * fresnel_color;
	specular_light += spec * specular_amount * light_attenuation_ltc * cc_attenuation;
#endif // SPECULAR_TOON

	diffuse_accum += diffuse_light * direct_ao;
#ifndef SPECULAR_DISABLED
	specular_accum += specular_light * direct_ao;
#endif // !SPECULAR_DISABLED

#endif // LIGHT_CODE_USED
}


void reflection_process(
		uint ref_index, vec3 vertex, hvec3 ref_vec, hvec3 normal, half roughness,
#ifdef LIGHT_CLEARCOAT_USED
		hvec3 cc_ref_vec, half cc_roughness,
		inout hvec4 cc_reflection_accum,
#endif // LIGHT_CLEARCOAT_USED
		inout hvec4 ambient_accum, inout hvec4 reflection_accum
	)
{
	vec3 box_extents = reflections.data[ref_index].box_extents;
	vec3 local_pos = (reflections.data[ref_index].local_matrix * vec4(vertex, 1.0)).xyz;

	if (any(greaterThan(abs(local_pos), box_extents)))
		return;  // Out of the reflection box, skip.

	half blend = half(1.0);
	if (reflections.data[ref_index].blend_distance != 0.0)
	{
		vec3 axis_blend_distance = min(vec3(reflections.data[ref_index].blend_distance), box_extents);
		vec3 blend_axes_highp = abs(local_pos) - box_extents + axis_blend_distance;
		hvec3 blend_axes = hvec3(blend_axes_highp / axis_blend_distance);
		blend_axes = clamp(half(1.0) - blend_axes, hvec3(0.0), hvec3(1.0));
		blend = pow(blend_axes.x * blend_axes.y * blend_axes.z, half(2.0));
	}

	vec2 border_size = scene_data_block.data.reflection_atlas_border_size;
	if (reflections.data[ref_index].intensity > 0.0 && reflection_accum.a < half(1.0))
	{
		vec3 local_ref_vec = (reflections.data[ref_index].local_matrix * vec4(ref_vec, 0.0)).xyz;

		// Box Projection //
		if (reflections.data[ref_index].box_project)
		{
			vec3 nrdir = normalize(local_ref_vec);
			vec3 rbmax = (-local_pos + box_extents) / nrdir;
			vec3 rbmin = (-local_pos - box_extents) / nrdir;

			vec3 rbminmax = mix(rbmin, rbmax, greaterThan(nrdir, vec3(0.0, 0.0, 0.0)));

			float fa = min(min(rbminmax.x, rbminmax.y), rbminmax.z);
			vec3 posonbox = local_pos + nrdir * fa;
			local_ref_vec = posonbox - reflections.data[ref_index].box_offset;
		}

		vec4 reflection;
		half reflection_blend = max(half(0.0), blend - reflection_accum.a);

		float roughness_lod = sqrt(roughness) * MAX_ROUGHNESS_LOD;
		vec2 reflection_uv = vec3_to_oct_with_border(local_ref_vec, border_size);
		reflection.rgb = textureLod(sampler2DArray(reflection_atlas, DEFAULT_SAMPLER_LINEAR_WITH_MIPMAPS_CLAMP), vec3(reflection_uv, reflections.data[ref_index].index), roughness_lod).rgb;

#ifdef USE_IRRADIANCE_MATCHING
		// Divide reflected irradiance out of radiance.
		float lo_irradiance = dot(textureLod(sampler2DArray(reflection_atlas, DEFAULT_SAMPLER_LINEAR_WITH_MIPMAPS_CLAMP), vec3(reflection_uv, reflections.data[ref_index].index), MAX_ROUGHNESS_LOD).rgb, vec3(1.0/3.0));
		reflection.rgb *= IRR_MATCH_LAMBDA_N / (lo_irradiance+ IRR_MATCH_LAMBDA_D);
#endif // USE_IRRADIANCE_MATCHING
		
		reflection.rgb *= reflections.data[ref_index].exposure_normalization * reflections.data[ref_index].intensity * REFLECTION_MULTIPLIER;
		reflection.a = reflection_blend;
		reflection.rgb *= reflection.a;

		reflection_accum += reflection;
	}

#ifdef LIGHT_CLEARCOAT_USED
	if (reflections.data[ref_index].intensity > 0.0 && cc_reflection_accum.a < half(1.0))
	{
		vec3 local_cc_ref_vec = (reflections.data[ref_index].local_matrix * vec4(cc_ref_vec, 0.0)).xyz;

		// Box Projection //
		if (reflections.data[ref_index].box_project)
		{
			vec3 nrdir = normalize(local_cc_ref_vec);
			vec3 rbmax = (-local_pos + box_extents) / nrdir;
			vec3 rbmin = (-local_pos - box_extents) / nrdir;

			vec3 rbminmax = mix(rbmin, rbmax, greaterThan(nrdir, vec3(0.0, 0.0, 0.0)));

			float fa = min(min(rbminmax.x, rbminmax.y), rbminmax.z);
			vec3 posonbox = local_pos + nrdir * fa;
			local_cc_ref_vec = posonbox - reflections.data[ref_index].box_offset;
		}

		vec4 cc_reflection;
		half cc_reflection_blend = max(half(0.0), blend - cc_reflection_accum.a);

		float cc_roughness_lod = sqrt(cc_roughness) * MAX_ROUGHNESS_LOD;
		vec2 cc_reflection_uv = vec3_to_oct_with_border(local_cc_ref_vec, border_size);
		cc_reflection.rgb = hvec3(textureLod(sampler2DArray(reflection_atlas, DEFAULT_SAMPLER_LINEAR_WITH_MIPMAPS_CLAMP), vec3(cc_reflection_uv, reflections.data[ref_index].index), cc_roughness_lod).rgb);

#ifdef USE_IRRADIANCE_MATCHING
		// Divide reflected irradiance out of radiance.
		float cc_lo_irradiance = dot(textureLod(sampler2DArray(reflection_atlas, DEFAULT_SAMPLER_LINEAR_WITH_MIPMAPS_CLAMP), vec3(cc_reflection_uv, reflections.data[ref_index].index), MAX_ROUGHNESS_LOD).rgb, vec3(1.0/3.0));
		cc_reflection.rgb *= IRR_MATCH_LAMBDA_N / (cc_lo_irradiance + IRR_MATCH_LAMBDA_D);
#endif // USE_IRRADIANCE_MATCHING

		cc_reflection.rgb *= reflections.data[ref_index].exposure_normalization * reflections.data[ref_index].intensity * REFLECTION_MULTIPLIER;
		cc_reflection.a = cc_reflection_blend;
		cc_reflection.rgb *= cc_reflection.a;

		cc_reflection_accum += cc_reflection;
	}
#endif // LIGHT_CLEARCOAT_USED

	if (ambient_accum.a >= half(1.0)) {
		return;
	}

	switch (reflections.data[ref_index].ambient_mode) {
		case REFLECTION_AMBIENT_DISABLED: {
			//do nothing
		} break;
		case REFLECTION_AMBIENT_ENVIRONMENT: {
			vec3 local_amb_vec = (reflections.data[ref_index].local_matrix * vec4(normal, 0.0)).xyz;
			hvec4 ambient_out;
			half ambient_blend = max(half(0.0), blend - ambient_accum.a);

			float roughness_lod = MAX_ROUGHNESS_LOD;
			vec2 ambient_uv = vec3_to_oct_with_border(local_amb_vec, border_size);
			ambient_out.rgb = hvec3(textureLod(sampler2DArray(reflection_atlas, DEFAULT_SAMPLER_LINEAR_WITH_MIPMAPS_CLAMP), vec3(ambient_uv, reflections.data[ref_index].index), roughness_lod).rgb);
			ambient_out.rgb *= half(reflections.data[ref_index].exposure_normalization);
			ambient_out.a = ambient_blend;
			ambient_out.rgb *= ambient_out.a;
			ambient_accum += ambient_out;
		} break;
		case REFLECTION_AMBIENT_COLOR: {
			hvec4 ambient_out;
			half ambient_blend = max(half(0.0), blend - ambient_accum.a);

			ambient_out.rgb = hvec3(reflections.data[ref_index].ambient);
			ambient_out.a = ambient_blend;
			ambient_out.rgb *= ambient_out.a;
			ambient_accum += ambient_out;
		} break;
	}
}
