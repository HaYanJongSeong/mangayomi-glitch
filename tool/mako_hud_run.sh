#!/usr/bin/bash
# One private runtime file per process; never persist player output or URLs.
if [[ -z ${XDG_RUNTIME_DIR:-} || ! -d $XDG_RUNTIME_DIR || ! -x /usr/bin/stdbuf ]]; then
  exec "$@"
fi
hud=$(mktemp -d "$XDG_RUNTIME_DIR/glitch-mako.XXXXXXXX") || exec "$@"
export MANGAYOMI_MAKO_SAMPLE="$hud/sample" MAKO_PRESENT_DIAGNOSTICS=1
exec /usr/bin/stdbuf -oL "$@" > >(
  /usr/bin/gawk -v file="$hud/sample" '
    /^MAKO Renderer: present diagnostics: operation=present-phase-summary / {
      delete v
      for(i=1;i<=NF;i++){split($i,pair,"=");v[pair[1]]=pair[2]}
      if(v["context"] !~ /^[0-9]+$/ || v["frame"] !~ /^[0-9]+$/ || v["sequence"] !~ /^[0-9]+$/ || v["sample_end_monotonic_ms"] !~ /^[0-9]+$/) next
      dt=v["sample_end_monotonic_ms"]-tm; df=v["frame"]-fr; ds=v["sequence"]-sq
      if(ctx==v["context"] && dt>=300 && dt<3000 && df>0 && ds>=df && ds<=df*3){
        printf "base_fps=%f observed_output_fps=%f generated_presented=%d counter_estimate=1\n",df*1000/dt,ds*1000/dt,ds-df >file; close(file)
      }
      printf "GlitchPresent pid=%d context=%s time_ms=%d frame=%d sequence=%d\n",v["pid"],v["context"],v["sample_end_monotonic_ms"],v["frame"],v["sequence"];fflush()
      ctx=v["context"];tm=v["sample_end_monotonic_ms"];fr=v["frame"];sq=v["sequence"];next
    }
    /^MAKO Renderer: present diagnostics: operation=(adaptive|fixed)-plan / && /generated_presented=/ {
      for(i=1;i<=NF;i++) if($i~/^(generated_presented|base_fps|observed_output_fps)=[0-9.]+$/) printf "%s ",$i >file
      print "" >file;close(file);next
    }
    /^MAKO Renderer: present diagnostics:/ {next}
    {print;fflush()}'
  /usr/bin/rm -f -- "$hud/sample"
  /usr/bin/rmdir -- "$hud"
) 2>&1