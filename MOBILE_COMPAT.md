# 手机端后处理全部失效：原因分析与修复（GLSL ES）

## 结论（TL;DR）

电脑版正常、手机版没有任何后处理，**直接原因是 `ls_outline_shader_ne.fragment` 在手机的 GLSL ES 编译器上编译失败**，不是 UI、`SetParameter` 或资源包没加载。后处理只有一个自定义材质 pass，它编译失败后整个 `ls_outline_shader_ne_outline` 都不会输出，所以描边、纸世界、卡通渲染看起来全部消失。

首要错误只有一行：

```glsl
rampValue = pow((1 - depth) * LinearDepthMultiplier, LinearDepthBias);
```

`1` 是 `int` 字面量，`depth` 是 `float`。桌面 GLSL 接受 `int -> float` 隐式转换，**GLSL ES（100 和 300 es 都是）不允许**，报：

```
'-' : wrong operand types: no operation '-' exists that takes a left-hand operand
of type 'const int' and a right operand of type 'in highp float'
```

这是**编译期**错误，与 `LINEAR_DEPTH` 运行时是 ON 还是 OFF 无关：CC 仍会解析并类型检查整个函数。

该行是提交 `fe3486c`（线性深度修复）加进来的，老版本这里写的是 `0.001` 常量，所以这是后来才出现的手机端回归。

## 手机/电脑表现为什么不同

| 项 | 电脑（ModPC） | 手机（GLES，尤其是 `#version 100`） |
|---|---|---|
| `1 - depth` | 桌面 GLSL 隐式转 float，能编过 | GLSL ES 禁止隐式转换，**编译失败** |
| `inverse(PROJ)` | 有内置函数 | GLSL ES 1.00 没有 `inverse()`；GLES3 才有 |
| `dFdx` / `dFdy` | 核心函数 | GLSL ES 1.00 必须写 `#extension GL_OES_standard_derivatives : enable` |
| 深度采样精度 | 默认 highp/float，足够 | `sampler2D` 默认精度可能是 lowp，深度差会被抹平 |

网易的 `fragmentVersionCentroidUV.h` 会根据设备给 shader 前加 `#version 100` 或 `#version 300 es`，所以 **GLES2 和 GLES3 两条路径都要能编译**。电脑能过只代表桌面规则；手机端第一条 `1 - depth` 就过不了，后面两条在 GLES2 设备上还会继续报错。

## 离线验证（已做）

用 glslang 16.7.0 + 网易 3.11.0.499929 自带 `data/shaders/glsl` 头文件，按引擎方式补 `#version` 后编译：

| 阶段 | `#version 100` | `#version 300 es` |
|---|---|---|
| 修复前 | 失败：`int - float`；随后还会报 `inverse`、derivative 未开启 | 失败：只有 `int - float` |
| 仅改 `1.0` 后 | 失败：`inverse : no matching overloaded function found` | **通过** |
| 最终修复后 | **通过（exit 0）** | **通过（exit 0）** |

结论与现象完全吻合：走 GLES3 的手机只被 `1 - depth` 卡住；即使只改这个，走 GLES2 的旧手机仍会在 `inverse()` 和导数函数上失败，所以一并修掉。

## 已实施的修复（`addon/LSOutlineShaderNE_Res/shaders/glsl/ls_outline_shader_ne.fragment`）

1. **`1 - depth` → `1.0 - depth`**（当前第 101 行）。唯一的彻底阻塞项。
2. **GLES2 导数扩展**（第 5–7 行）：
   ```glsl
   #if __VERSION__ < 300
   #extension GL_OES_standard_derivatives : enable
   #endif
   ```
   并把 `dFdx/dFdy` 回退包在 `#if __VERSION__ >= 300 || defined(GL_OES_standard_derivatives)` 里（第 190–197 行）。
3. **删除 `inverse(PROJ)` / `gbufferProjectionInverse`**。线性深度改为直接由窗口深度和近远平面恢复：
   ```glsl
   float n = 0.025;            // 引擎近平面（官方 depth_sample.fragment 同值）
   float f = far;              // FAR_CHUNKS_DISTANCE
   float viewDistance = (f * n) / (f - depth * (f - n));
   ```
   这与原 `-screenSpaceToViewSpace(depth, inverse(PROJ))` 在标准透视投影下代数等价（depth=0 → n，depth=1 → f），逐像素省掉一次 4×4 矩阵求逆，也解决 GLSL ES 1.00 没有 `inverse()` 的问题。
4. **深度采样器显式 `highp`**（第 41 行）：`LAYOUT_BINDING(2) uniform highp sampler2D TEXTURE_2;`，避免手机把深度采样成 lowp 后，`THRESHOLD` 附近的深度差被量化掉。
5. 保留了原描边判定、`SCREEN_VALUE`、`RIM_OFFECT`、`OUTLINE_MODE`、CEL/纸世界逻辑不变；深度归一化（`1.0 - distance/far`）也保持不变。

> 说明：这次改的是**着色器类型和深度线性化的实现方式**，不是效果参数。原线性深度在电脑上如果依赖 `PROJ` 的可用性，现在这个公式反而更稳、更快。

## 重新导入手机后仍然没有效果时的排查顺序

1. **确认手机加载的是新资源包**：网易有资源包缓存，重新导入/打包时最好把两个 `manifest.json` 的 `version` 一起升一下（例如 `[1,0,1]` → `[1,0,2]`），再重进测试世界。
2. 过滤手机日志前缀 `[LSOutlineShaderNE]`，正常应看到：
   - `post-process order: ...`
   - `AddPostProcess(outline) -> True`
   - `post-process parameters applied`
   如果 `AddPostProcess -> False` 或日志里有 `ERROR: 0:...` 的 GLSL 编译错误，把该行发出来；说明还有本机驱动特有的语法/扩展问题。
3. 如果 UI 能开、`AddPostProcess` 为 True 但画面仍没变化，检查**世界使用的渲染引擎**：本项目走的是 OpenGL 旧材质管线。3.9 起 RenderDragon/OpenGL 合包、默认 OpenGL，但 MC Studio 建世界时可以选渲染引擎；若世界选了 **RenderDragon（渲染龙）**，`materials/postprocess.material` + `shaders/glsl` 不会按这套方式加载，需要改用 OpenGL 世界。RenderDragon 的 ShaderSDK（CSS）是另一套接口，且截至目前后处理仍在制作中，不能直接拿来加载这份 GLSL。
4. 如果手机上连“暂停菜单 → 模组 → 描边光影”和面板都没有，那是行为包 Python 没跑起来（手机测试端是否启用行为包/脚本），另行排查，不是本 shader 的问题。

## 参考（网易官方同版本文件，本机 3.11.0.499929）

- `data/shaders/glsl/fragmentVersionCentroidUV.h`：`#if __VERSION__ >= 300 ... #else // version 100`，以及 v300 下 `gl_FragColor -> FragColor` 的宏。
- `data/shaders/glsl/depth_sample.fragment`：`DepthToViewZ(z,n,f) = (f*n)/(f-z*(f-n))`，`n=0.025`、`f=FAR_CHUNKS_DISTANCE`；深度采样使用同样的约定。
- `data/shaders/glsl/pbr_crystal_00.fragment`：在 `#if __VERSION__ < 300` 下显式 `#extension GL_OES_standard_derivatives : enable`，说明 GLES2 需要声明。
- `resource_packs/vanilla_netease/shaders/glsl/2024s3_mirrorholo_util.h`、`shaders/tutorial/glsl/scan_map.fragment`：官方也会用 `inverse()`，但这依赖引擎/驱动提供该函数；GLSL ES 1.00 没有它，所以手机的 GLES2 路径不能无条件依赖。
- 网易更新日志 3.11：3.9 Beta 起 RenderDragon / OpenGL 合包、默认 OpenGL；RenderDragon 仅用于部分世界，GLSL 材质后处理只适用于 OpenGL 世界。
