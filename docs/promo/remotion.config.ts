// Remotion 渲染设置。浏览器用本机的 Chrome；不行就注释掉 setBrowserExecutable，让 Remotion 自己下载 headless shell。
import {Config} from '@remotion/cli/config';

Config.setBrowserExecutable('/Applications/Google Chrome.app/Contents/MacOS/Google Chrome');
Config.setVideoImageFormat('jpeg');
Config.setJpegQuality(92);
Config.setOverwriteOutput(true);
