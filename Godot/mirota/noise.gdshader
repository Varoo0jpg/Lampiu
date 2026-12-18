shader_type canvas_item;
render_mode unshaded, blend_disabled;

// Kisi tetap 640 x 360 agar besar bintik konsisten di monitor dan stream.
uniform sampler2D screen_image : hint_screen_texture, repeat_disable, filter_nearest;
uniform float strength = 0.0;
uniform float sample_id = 0.0;

float random_value(vec2 p, float seed) {
    vec3 q = fract(vec3(p, seed) * vec3(.1031, .11369, .13787));
    q += dot(q, q.yzx + 19.19);
    return fract((q.x + q.y) * q.z);
}

void fragment() {
    vec3 src = textureLod(screen_image, SCREEN_UV, 0.).rgb;
    vec2 pixel = floor(SCREEN_UV * vec2(640.,360.));
    float grain = random_value(pixel, sample_id) + random_value(pixel.yx, sample_id + 81.)
                + random_value(pixel, sample_id + 127.) - 1.5;
    float line = random_value(vec2(0., pixel.y), sample_id) - .5;
    // Variasi luminans dengan sedikit noise per baris.
    vec3 value = sqrt(max(src,vec3(0.0))) + strength * (grain + .24*line);
    COLOR = vec4(pow(clamp(value, vec3(0.), vec3(1.)),vec3(2.)),1.);
}
