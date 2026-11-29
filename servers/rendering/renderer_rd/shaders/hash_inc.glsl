////////////////////////////////////////////////////////////////////////////////
/// Pseudo-random, quasi-random, and low-discrepancy hashing functions.

#define RCP_F (1.0 / float(0xFFFFFFFFu))


// Bayer ordered-grid matrices //
float B2 (vec2 avCoords) { return mod(2.0 * avCoords.y + avCoords.x + 1.0, 4.0); }
float hash_bayer4 (vec2 avCoords)  // 4x4 = 16 values
{
	float P1 = B2(mod(avCoords, 2.0));
	float P2 = B2(floor(0.5 * mod(avCoords, 4.0)));
	return (1.0 / 15.0) * (4.0 * P1 + P2);
}
float hash_bayer8 (vec2 avCoords)  // 8x8 = 64 values
{
	float P1 = B2(mod(avCoords, 2.0));
	float P2 = B2(floor(0.5 * mod(avCoords, 4.0)));
	float P4 = B2(floor(0.25 * mod(avCoords, 8.0)));
	return (1.0 / 63.0) * (4.0 * (4.0 * P1 + P2) + P4);
}
float hash_bayer16 (vec2 avCoords) // 16x16 = 256 values
{
	float P1 = B2(mod(avCoords, 2.0));
	float P2 = B2(floor(0.5 * mod(avCoords, 4.0)));
	float P4 = B2(floor(0.25 * mod(avCoords, 8.0)));
	float P8 = B2(floor(0.125 * mod(avCoords, 16.0)));
	return (1.0 / 255.0) * (4.0 * (4.0 * (4.0 * P1 + P2) + P4) + P8);
}
// -----------------------------------------------------------------------------


// Sine-less pseudo-random noise by David Hoskins //
// See: https://www.shadertoy.com/view/4djSRW
float hash_random_1 (in float p)
{
	p = fract(p * 0.1031);
	p *= p + 33.33;
	p *= p + p;
	return fract(p);
}
float hash_random_1 (in vec2 p)
{
	vec3 p3  = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}
float hash_random_1 (in vec3 p3)
{
	p3  = fract(p3 * 0.1031);
	p3 += dot(p3, p3.zyx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}
float hash_random_1 (in vec4 p4)
{
	p4 = fract(p4 * vec4(0.1031, 0.1030, 0.0973, 0.1099));
	p4 += dot(p4, p4.wzxy + 33.33);
	return fract((p4.x + p4.y) * (p4.z + p4.w));
}

vec2 hash_random_2 (in float p)
{
	vec3 p3 = fract(vec3(p,p,p) * vec3(0.1031, 0.1030, 0.0973));
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.xx+p3.yz) * p3.zy);
}
vec2 hash_random_2 (in vec2 p)
{
	vec3 p3 = fract(vec3(p.xyx) * vec3(0.1031, 0.1030, 0.0973));
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.xx+p3.yz) * p3.zy);
}
vec2 hash_random_2 (in vec3 p3)
{
	p3 = fract(p3 * vec3(0.1031, 0.1030, 0.0973));
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.xx+p3.yz) * p3.zy);
}

vec3 hash_random_3 (in float p)
{
	vec3 p3 = fract(vec3(p,p,p) * vec3(0.1031, 0.1030, 0.0973));
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.xxy+p3.yzz) * p3.zyx); 
}
vec3 hash_random_3 (in vec2 p)
{
	vec3 p3 = fract(vec3(p.xyx) * vec3(0.1031, 0.1030, 0.0973));
	p3 += dot(p3, p3.yxz + 33.33);
	return fract((p3.xxy+p3.yzz) * p3.zyx);
}
vec3 hash_random_3 (in vec3 p3)
{
	p3 = fract(p3 * vec3(0.1031, 0.1030, 0.0973));
	p3 += dot(p3, p3.yxz + 33.33);
	return fract((p3.xxy + p3.yxx) * p3.zyx);
}

vec4 hash_random_4 (in float p)
{
	vec4 p4 = fract(vec4(p,p,p,p) * vec4(0.1031, 0.1030, 0.0973, 0.1099));
	p4 += dot(p4, p4.wzxy + 33.33);
	return fract((p4.xxyz + p4.yzzw) * p4.zywx);
}
vec4 hash_random_4 (in vec2 p)
{
	vec4 p4 = fract(p.xyxy * vec4(0.1031, 0.1030, 0.0973, 0.1099));
	p4 += dot(p4, p4.wzxy + 33.33);
	return fract((p4.xxyz + p4.yzzw) * p4.zywx);
}
vec4 hash_random_4 (in vec3 p)
{
	vec4 p4 = fract(p.xyzx * vec4(0.1031, 0.1030, 0.0973, 0.1099));
	p4 += dot(p4, p4.wzxy + 33.33);
	return fract((p4.xxyz + p4.yzzw) * p4.zywx);
}
vec4 hash_random_4 (in vec4 p4)
{
	p4 = fract(p4 * vec4(0.1031, 0.1030, 0.0973, 0.1099));
	p4 += dot(p4, p4.wzxy + 33.33);
	return fract((p4.xxyz + p4.yzzw) * p4.zywx);
}

// Pseudo-random noise with pseudo-gaussian distribution by averaging four layers of noise.
float hash_random_gauss4 (in vec2 p)
{
	return dot(hash_random_4(p), vec4(0.25));
}
// -----------------------------------------------------------------------------


// Interleaved Gradient Noise by Jorge Jimenez //
// Optimized for sampling within a 3x3 neighborhood.
// See: https://www.iryoku.com/next-generation-pt-processing-in-call-of-duty-advanced-warfare
float hash_interleaved_gradient (in vec2 p)
{
	const vec3 magic = vec3(0.06711056, 0.00583715, 52.9829189);
	return fract(magic.z * fract(dot(p, magic.xy)));
}
// -----------------------------------------------------------------------------


// Plus-shaped low-discrepancy grid by Alan Wolfe //
// Optimized for sampling within a cardinal-direction (+) neighborhood.
// See: https://blog.demofox.org/2022/02/01/two-low-discrepancy-grids-plus-shaped-sampling-ldg-and-r2-ldg/
float hash_plus_grid (in vec2 p)
{
	return fract((p.x + p.y * 3.0 + 0.5) * 0.2);
}
// -----------------------------------------------------------------------------


// Quasirandom R-Sequence by Dr. Martin Roberts //
// See: http://extremelearning.com.au/unreasonable-effectiveness-of-quasirandom-sequences/
#define R1_G   1.6180339887498948482
#define R1_A1  1.0 / R1_G
#define R2_G   1.32471795724474602596
#define R2_A1  1.0 / R2_G
#define R2_A2  1.0 / (R2_G*R2_G)
float hash_r1_seq (in float p)
{
	return fract(p * R1_A1);
}
vec2 hash_r2_seq (in float p)
{
	return vec2(fract(p * R2_A1),
				fract(p * R2_A2));
}
vec2 hash_r2_seq (in vec2 p)
{
	return vec2(fract(p.x * R2_A1),
				fract(p.y * R2_A2));
}
float hash_r2_grid (in vec2 p)
{
	return fract(p.x * R2_A1 +
	             p.y * R2_A2);
}
// -----------------------------------------------------------------------------


// PCG Integer Hash //
// See: https://www.pcg-random.org/
//      https://www.reedbeta.com/blog/hash-functions-for-gpu-rendering/
uint PCG (uint v)
{
	uint state = v * 747796405u + 2891336453u;
	uint word = ((state >> ((state >> 28u) + 4u)) ^ state) * 277803737u;
	return (word >> 22u) ^ word;
}
float hash_pcg (in float p)
{
	return float(PCG(uint(p))) * RCP_F;
}
float hash_pcg (in vec2 p)
{
	return float(PCG(PCG(uint(p.x)) + uint(p.y))) * RCP_F;
}
float hash_pcg (in vec3 p)
{
	return float(PCG(PCG(PCG(uint(p.x)) + uint(p.y)) + uint(p.z))) * RCP_F;
}
// -----------------------------------------------------------------------------


// "hash1" from "Toolbox of Noisey Goodness" by James Harnett //
// See: https://www.shadertoy.com/view/4dVBzz
#define M1 1597334677u     // 1719413*929
#define M2 3812015801u     // 140473*2467*11
#define M3 3299493293u     // 467549*7057
uint iHash (uint n)  { return n*(n^(n>>15)); }
float hash_int (in float p)
{
	return float(iHash(uint(p) * M1)) * RCP_F;
}
float hash_int (in vec2 p)
{
	return float(iHash((uint(p.x) * M1 ^ uint(p.y) * M2))) * RCP_F;
}
// -----------------------------------------------------------------------------


// Combination of Interleaved Gradient Noise and R2 Grid Sequence.
// Mitigates the structured artifacting inherent to both while preserving their smoothness.
float hash_interleaved_r2 (in vec2 p, in float seed)
{
    return fract((hash_interleaved_gradient(p) - hash_r2_grid(p)) + seed);
}
