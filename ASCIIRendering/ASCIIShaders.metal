
//
//  ASCIIShaders.metal
//  ASCIIRendering
//

#include <metal_stdlib>
using namespace metal;

// Pushed per-frame by the CPU
struct Uniforms {
    uint2  gridSize;   // (columns, rows)
    float2 cellSize;   // pixel size of one cell (viewWidth/columns, viewHeight/rows)
    float2 viewSize;   // total view size in pixels
};

// ─── Vertex stage ────────────────────────────────────────────────────────────

struct VertexOut {
    float4 position [[position]];
    float2 uv;        // 0..1 over the full view
};

// Full-screen triangle trick
vertex VertexOut ascii_vert(uint vid [[vertex_id]]) {
    // Positions in NDC for a triangle that covers the full clip space
    float2 positions[3] = {
        float2(-1, -1),
        float2( 3, -1),
        float2(-1,  3)
    };
    VertexOut out;
    out.position = float4(positions[vid], 0, 1);
    out.uv       = positions[vid] * 0.5 + 0.5;
    return out;
}

// ─── "O" glyph SDF ───────────────────────────────────────────────────────────
//
// We model "O" as an annulus (a ring) centred in the cell.
// p is in [0,1]^2 cell-local space.
// Returns negative inside the letter stroke, positive outside.

float sdfLetterO(float2 p) {
    // Map cell to [-1,1]
    float2 q  = p * 2.0 - 1.0;
    // Outer and inner radii of the stroke
    float outer = 0.72;
    float inner = 0.40;
    float r     = length(q);
    // SDF of the annulus
    return max(r - outer, inner - r);
}

// ─── Fragment stage ───────────────────────────────────────────────────────────

fragment float4 ascii_frag(VertexOut in               [[stage_in]],
                            constant Uniforms &u       [[buffer(0)]],
                            texture2d<float> brightTex [[texture(0)]]) {
    // Which cell are we in?
    float2 pixelPos  = in.uv * u.viewSize;
    float2 cellCoord = pixelPos / u.cellSize;           // float cell index
    uint2  cell      = uint2(floor(cellCoord));

    // Guard
    if (cell.x >= u.gridSize.x || cell.y >= u.gridSize.y) {
        return float4(0, 0, 0, 1);
    }

    // Position within cell [0,1]
    float2 cellLocal = fract(cellCoord);
    // Slight vertical squash to look more like a monospaced terminal
    cellLocal.y = cellLocal.y * 1.2 - 0.1;

    // Sample brightness from the texture
    // Texture rows go top→bottom matching screen space (y is flipped vs UV)
    uint2 texCoord   = uint2(cell.x, u.gridSize.y - 1 - cell.y);
    float bright     = brightTex.read(texCoord).r;

    // Glyph mask
    float d = sdfLetterO(cellLocal);
    // Soft edge
    float mask = 1.0 - smoothstep(-0.04, 0.04, d);

    // Base green-phosphor colour, scaled by brightness
    float3 colour = float3(0.0, 1.0, 0.25) * bright;

    return float4(colour * mask, 1.0);
}
