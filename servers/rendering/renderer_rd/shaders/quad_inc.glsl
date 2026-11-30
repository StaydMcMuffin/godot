////////////////////////////////////////////////////////////////////////////////
/// Functions for passing and manipulating values within a 2x2 texel quad.

#extension GL_KHR_shader_subgroup_quad : enable


/// Perform quad-gradient smoothing on the target variable.
void quad_smooth (inout float v)
{
    const vec2 guh[4] = vec2[4](
        vec2( 1, 1), vec2(-1, 1),
        vec2( 1,-1), vec2(-1,-1)
	);

	//int texel_id = int(floor(fract(gl_FragCoord.x * 0.5) * 2.0) + floor(fract(gl_FragCoord.y * 0.5) * 2.0) * 2.0);
	int texel_id = (int(gl_FragCoord.x) % 2) + (int(gl_FragCoord.y) % 2) * 2;

    // Fetch value from quad corners.
	vec4 v_quad = vec4(
		subgroupQuadBroadcast(v, 0),
		subgroupQuadBroadcast(v, 1),
		subgroupQuadBroadcast(v, 2),
		subgroupQuadBroadcast(v, 3)
	);

    // Calculate gradient over the quad surface.
	vec2 quad_grad = vec2(
			((v_quad[0] - v_quad[1]) + (v_quad[2] - v_quad[3])) * 0.25,
			((v_quad[0] - v_quad[2]) + (v_quad[1] - v_quad[3])) * 0.25
	);
    quad_grad *= guh[texel_id];  // Flip gradient orientation to match current corner.

    // Apply gradient over quad mean and clamp result to original bounds.
	v = dot(v_quad, vec4(0.25)) + quad_grad.x + quad_grad.y;
}

/// Perform clamped quad-gradient smoothing on the target variable.
void quad_smooth_clamped (inout float v)
{
    const vec2 guh[4] = vec2[4](
        vec2( 1, 1), vec2(-1, 1),
        vec2( 1,-1), vec2(-1,-1)
	);

	//int texel_id = int(floor(fract(gl_FragCoord.x * 0.5) * 2.0) + floor(fract(gl_FragCoord.y * 0.5) * 2.0) * 2.0);
	int texel_id = (int(gl_FragCoord.x) % 2) + (int(gl_FragCoord.y) % 2) * 2;

    // Fetch value from quad corners.
	vec4 v_quad = vec4(
		subgroupQuadBroadcast(v, 0),
		subgroupQuadBroadcast(v, 1),
		subgroupQuadBroadcast(v, 2),
		subgroupQuadBroadcast(v, 3)
	);

    // Get minmax.
    float v_min = min(min(v_quad[0], v_quad[1]), min(v_quad[2], v_quad[3]));
	float v_max = max(max(v_quad[0], v_quad[1]), max(v_quad[2], v_quad[3]));

    // Calculate gradient over the quad surface.
	vec2 quad_grad = vec2(
			((v_quad[0] - v_quad[1]) + (v_quad[2] - v_quad[3])) * 0.25,
			((v_quad[0] - v_quad[2]) + (v_quad[1] - v_quad[3])) * 0.25
	);
    quad_grad *= guh[texel_id];  // Flip gradient orientation to match current corner.

    // Apply gradient over quad mean and clamp result to original bounds.
	v = clamp(dot(v_quad, vec4(0.25)) + quad_grad.x + quad_grad.y, v_min, v_max);
}

/// Return the average value of a given variable from all four quad corners.
float quad_average (in float v)
{
	vec4 v_quad = vec4(
		subgroupQuadBroadcast(v, 0),
		subgroupQuadBroadcast(v, 1),
		subgroupQuadBroadcast(v, 2),
		subgroupQuadBroadcast(v, 3)
	);
	return dot(v_quad, vec4(0.25));
}

/// Return the sum of a given variable's values from all four quad corners.
float quad_sum (in float v)
{
	vec4 v_quad = vec4(
		subgroupQuadBroadcast(v, 0),
		subgroupQuadBroadcast(v, 1),
		subgroupQuadBroadcast(v, 2),
		subgroupQuadBroadcast(v, 3)
	);
	return dot(v_quad, vec4(1.0));
}

/// Return the maximum value for a given variable from all four quad corners.
float quad_max (in float v)
{
	vec4 v_quad = vec4(
		subgroupQuadBroadcast(v, 0),
		subgroupQuadBroadcast(v, 1),
		subgroupQuadBroadcast(v, 2),
		subgroupQuadBroadcast(v, 3)
	);
	return max(max(v_quad[0], v_quad[1]), max(v_quad[2], v_quad[3]));
}
int quad_max (in int v)
{
	ivec4 v_quad = ivec4(
		subgroupQuadBroadcast(v, 0),
		subgroupQuadBroadcast(v, 1),
		subgroupQuadBroadcast(v, 2),
		subgroupQuadBroadcast(v, 3)
	);
	return max(max(v_quad[0], v_quad[1]), max(v_quad[2], v_quad[3]));
}
uint quad_max (in uint v)
{
	uvec4 v_quad = uvec4(
		subgroupQuadBroadcast(v, 0),
		subgroupQuadBroadcast(v, 1),
		subgroupQuadBroadcast(v, 2),
		subgroupQuadBroadcast(v, 3)
	);
	return max(max(v_quad[0], v_quad[1]), max(v_quad[2], v_quad[3]));
}

/// Return the minimum value for a given variable from all four quad corners.
float quad_min (in float v)
{
	vec4 v_quad = vec4(
		subgroupQuadBroadcast(v, 0),
		subgroupQuadBroadcast(v, 1),
		subgroupQuadBroadcast(v, 2),
		subgroupQuadBroadcast(v, 3)
	);
	return min(min(v_quad[0], v_quad[1]), min(v_quad[2], v_quad[3]));
}
int quad_min (in int v)
{
	ivec4 v_quad = ivec4(
		subgroupQuadBroadcast(v, 0),
		subgroupQuadBroadcast(v, 1),
		subgroupQuadBroadcast(v, 2),
		subgroupQuadBroadcast(v, 3)
	);
	return min(min(v_quad[0], v_quad[1]), min(v_quad[2], v_quad[3]));
}
uint quad_min (in uint v)
{
	uvec4 v_quad = uvec4(
		subgroupQuadBroadcast(v, 0),
		subgroupQuadBroadcast(v, 1),
		subgroupQuadBroadcast(v, 2),
		subgroupQuadBroadcast(v, 3)
	);
	return min(min(v_quad[0], v_quad[1]), min(v_quad[2], v_quad[3]));
}
