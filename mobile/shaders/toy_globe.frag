#version 460 core
#include <flutter/runtime_effect.glsl>

uniform vec2 uCenter;
uniform float uRadius;
uniform float uLongitude;
uniform float uLatitude;
uniform sampler2D uSurface;
out vec4 fragColor;

void main() {
  vec2 p = (FlutterFragCoord().xy - uCenter) / uRadius;
  float d = dot(p,p);
  float edge = clamp((1.0 - sqrt(d)) * uRadius, 0.0, 1.0);
  float northScreen = -p.y;
  float z = sqrt(max(0.0, 1.0-d));
  float latitude = asin(clamp(cos(uLatitude)*northScreen + sin(uLatitude)*z, -1.0, 1.0));
  float face = cos(uLatitude)*z - sin(uLatitude)*northScreen;
  float longitude = uLongitude + atan(p.x, face);
  vec2 uv = vec2(fract(longitude/6.28318530718 + 0.5), 0.5-latitude/3.14159265359);
  vec3 base = texture(uSurface,uv).rgb;
  vec3 normal = vec3(p.x, northScreen, z);
  float lamp = dot(normal, normalize(vec3(-0.63,0.77,1.04)));
  float shade = 0.56 + 0.52 * smoothstep(-0.52, 0.94, lamp);
  vec3 color = base * mix(vec3(0.66,0.78,0.91), vec3(1.03,1.02,0.98), shade);
  color *= 0.88 + 0.14 * lamp;
  float rim = pow(1.0-z, 2.1);
  color += rim * vec3(0.13,0.24,0.27);
  float sheen = pow(max(0.0, dot(normal,normalize(vec3(-0.35,0.49,1.0)))),16.0);
  color += sheen * vec3(0.052,0.055,0.047);
  fragColor = vec4(color*edge, edge);
}
