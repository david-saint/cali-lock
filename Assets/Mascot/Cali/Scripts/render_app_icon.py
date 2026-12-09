"""
render_app_icon.py — renders CALI's helmet as a padlock (bone-vinyl shackle, volt eyes) on transparent alpha
for the CaliLock app icons, in the rest pose with a front orthographic camera. See compose_app_icons.py for the
command line and the compositing step.
"""
import bpy, sys, math, os, argparse
from mathutils import Vector
argv=sys.argv[sys.argv.index("--")+1:]
p=argparse.ArgumentParser(); p.add_argument("--out"); p.add_argument("--res",type=int,default=600); p.add_argument("--samples",type=int,default=32)
p.add_argument("--variant",default="lock"); p.add_argument("--elev",type=float,default=0.10); p.add_argument("--yaw",type=float,default=0.0)
p.add_argument("--shackle_w",type=float,default=0.088); p.add_argument("--shackle_h",type=float,default=0.10); p.add_argument("--tube",type=float,default=0.026)
p.add_argument("--ortho",type=float,default=0.62); p.add_argument("--cz",type=float,default=1.03)
a=p.parse_args(argv)
sc=bpy.context.scene
arm=bpy.data.objects["CaliArmature"]; arm.data.pose_position='REST'
bpy.context.view_layer.update()
keep={"lock":{"Cali_Head","Cali_Eye_L","Cali_Eye_R"},
      "portrait":{"Cali_Head","Cali_Eye_L","Cali_Eye_R","Cali_Neck_Core","Cali_Torso_Upper","Cali_ShoulderJoint_L_Ball","Cali_ShoulderJoint_R_Ball","Cali_ShoulderJoint_L_Collar","Cali_ShoulderJoint_R_Collar","Cali_UpperArm_L","Cali_UpperArm_R"}}[a.variant]
for o in bpy.data.objects:
    if o.type=="MESH": o.hide_render = o.name not in keep
# head bounds in rest
dg=bpy.context.evaluated_depsgraph_get()
o=bpy.data.objects["Cali_Head"].evaluated_get(dg); m=o.to_mesh(); vs=[o.matrix_world@v.co for v in m.vertices]
xmin=min(v.x for v in vs); xmax=max(v.x for v in vs); zmax=max(v.z for v in vs); zmin=min(v.z for v in vs); ymin=min(v.y for v in vs)
cx=(xmin+xmax)/2; cy=(min(v.y for v in vs)+max(v.y for v in vs))/2
print("HEAD", xmin,xmax,zmin,zmax, cx, cy)
if a.variant=="lock":
    # U-shaped shackle from a bezier-free poly curve with round bevel
    cu=bpy.data.curves.new("Shackle","CURVE"); cu.dimensions='3D'; cu.bevel_depth=a.tube; cu.bevel_resolution=8; cu.use_fill_caps=True
    sp=cu.splines.new('POLY'); pts=[]
    w=a.shackle_w; base=zmax-0.05; top=zmax+a.shackle_h
    legtop=top-w
    N=48
    pts.append((cx-w,cy,base)); pts.append((cx-w,cy,legtop))
    for i in range(1,N):
        t=math.pi - math.pi*i/N
        pts.append((cx+w*math.cos(t),cy,legtop+w*math.sin(t)))
    pts.append((cx+w,cy,legtop)); pts.append((cx+w,cy,base))
    sp.points.add(len(pts)-1)
    for i,pt in enumerate(pts): sp.points[i].co=(*pt,1)
    ob=bpy.data.objects.new("Shackle",cu); bpy.context.collection.objects.link(ob)
    ob.data.materials.append(bpy.data.materials["Mat_BoneVinyl"])
floor=bpy.data.objects.get("Studio_Floor"); floor.hide_render=True
sc.render.engine="CYCLES"; sc.cycles.device="CPU"; sc.cycles.samples=a.samples; sc.cycles.use_denoising=True; sc.cycles.denoiser="OPENIMAGEDENOISE"
sc.render.resolution_x=sc.render.resolution_y=a.res; sc.render.resolution_percentage=100
sc.render.film_transparent=True; sc.render.image_settings.file_format="PNG"; sc.render.image_settings.color_mode="RGBA"
sc.view_settings.view_transform="AgX"; sc.view_settings.look="AgX - Medium High Contrast"; sc.view_settings.exposure=-0.1
cam=bpy.data.objects["CaliHeroCam"]; cam.data.type='ORTHO'; cam.data.ortho_scale=a.ortho
d=6.0; yaw=math.radians(a.yaw)
tgt=Vector((cx,cy,a.cz))
loc=tgt+Vector((math.sin(yaw)*d*math.cos(a.elev), -math.cos(yaw)*d*math.cos(a.elev), d*math.sin(a.elev)))
cam.location=loc; cam.rotation_euler=(tgt-loc).normalized().to_track_quat("-Z","Y").to_euler(); cam.data.clip_end=50
sc.camera=cam
sc.render.filepath=a.out; bpy.ops.render.render(write_still=True)
