# Miriam Linux · 0.9.667+glitch-miriam.31

앱 기준 버전은 `0.9.667+13419`이며 `.31`은 로컬 AppImage 패키지 번호다. 이 스냅샷에는 시스템 설정, MAKO 바이너리, 사용자 DB와 영상이 포함되지 않는다.

- Flutter 엔진: 사용한 포크의 기준 커밋 `1444baa0a3d64c5b8ea9dff1fa825292bbb58bcc`에서 Flutter 저장소 루트에 `tool/flutter-miriam-vulkan.patch`를 적용한다. `engine/src`에서 `ninja -C out/host_release -j4 flutter_linux_gtk`로 빌드한 라이브러리를 `GLITCH_VK_ENGINE`으로 지정한다. 이 패치는 해당 포크 기준이며 순정 SDK용이 아니다.
- media_kit: Linux `video_output.cc`가 있는 소스 사본에 `tool/mako-video.patch`를 적용한 뒤 릴리스 번들을 빌드한다. 앱에는 별도 프레임 조절기를 포함하지 않는다.
- Fcitx5: fcitx5-gtk 5.1.1 소스 루트에 `tool/fcitx5-gtk-5.1.1-owner.patch`를 적용하고 GTK3 모듈을 빌드한다. 최신 GCC에서 필요한 경우 CXXFLAGS에 `-include algorithm`을 추가한다. `GLITCH_FCITX_ROOT` 아래에 `gtk-3.0/3.0.0/immodules/im-fcitx5.so`와 호환되는 `libFcitx5GClient.so.2`를 둔다.
- 각 패치는 대상 소스에서 `git apply --check` 후 적용한다. 패키징 진입점은 `tool/package_linux_glitch.sh`다. MAKO 목표 60은 실제 표시 프레임 보증치가 아니다.
