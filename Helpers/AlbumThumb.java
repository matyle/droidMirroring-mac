// Runs once per preview batch as Android shell. No network or storage writes.
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.media.ThumbnailUtils;
import android.util.Base64;
import android.util.Size;
import java.io.*;
import java.nio.charset.StandardCharsets;

public final class AlbumThumb {
  static Bitmap small(File file, boolean video) throws Exception {
    if(video) {
      android.media.MediaMetadataRetriever r=new android.media.MediaMetadataRetriever();
      try {
        r.setDataSource(new android.media.MediaDataSource(){
          final RandomAccessFile src=new RandomAccessFile(file,"r");
          public synchronized int readAt(long pos,byte[] b,int off,int size) throws IOException{
            src.seek(pos);return src.read(b,off,size);
          }
          public long getSize() throws IOException{return src.length();}
          public void close() throws IOException{src.close();}
        });
        if(android.os.Build.VERSION.SDK_INT>=27) return r.getScaledFrameAtTime(0,2,300,300);
        return r.getFrameAtTime(0);
      } finally {r.release();}
    }
    BitmapFactory.Options opts = new BitmapFactory.Options();
    opts.inJustDecodeBounds=true;
    BitmapFactory.decodeFile(file.getPath(),opts);
    opts.inSampleSize=1;
    while (Math.max(opts.outWidth,opts.outHeight)/opts.inSampleSize>600) opts.inSampleSize*=2;
    opts.inJustDecodeBounds=false;
    Bitmap b=BitmapFactory.decodeFile(file.getPath(),opts);
    if (android.os.Build.VERSION.SDK_INT>=29 && b!=null) {
      try {
        android.media.ExifInterface ex=new android.media.ExifInterface(file);
        android.graphics.Matrix m=new android.graphics.Matrix();
        int o=ex.getAttributeInt("Orientation",1); if(o==2||o==4||o==5||o==7) m.postScale(-1,1);
        m.postRotate((o==3||o==4)?180:(o==6||o==7)?90:(o==5||o==8)?-90:0);
        if(!m.isIdentity()){
          Bitmap rotated=Bitmap.createBitmap(b,0,0,b.getWidth(),b.getHeight(),m,true);
          if(rotated!=b)b.recycle();
          b=rotated;
        }
      }catch(Exception ignored){}
    }
    return b;
  }
  public static void main(String[] args) {
    android.os.Looper.prepareMainLooper();
    boolean binary=args.length>0 && "--binary".equals(args[0]);
    int first=binary?1:0;
    DataOutputStream stream=new DataOutputStream(System.out);
    for(int i=first;i<args.length;i++){
      byte[] value=new byte[0];
      try {
        File file=new File(new String(Base64.decode(args[i].substring(1),Base64.DEFAULT),StandardCharsets.UTF_8)).getCanonicalFile();
        if (!file.getPath().startsWith("/storage/") || !file.isFile()) throw new IOException();
        Bitmap b=small(file,args[i].charAt(0)=='v');
        int n=Math.max(b.getWidth(),b.getHeight());
        if(n>300){
          Bitmap scaled=Bitmap.createScaledBitmap(b,Math.max(1,b.getWidth()*300/n),Math.max(1,b.getHeight()*300/n),true);
          if (scaled!=b) b.recycle();
          b=scaled;
        }
        ByteArrayOutputStream out=new ByteArrayOutputStream();
        b.compress(Bitmap.CompressFormat.JPEG,76,out); b.recycle();
        value=out.toByteArray();
      } catch(Throwable ignored) { /* Per-item failures are empty frames. */ }
      try {
        if(binary){
          stream.writeInt(0x444d4a31); // DMJ1
          stream.writeInt(i-first);
          stream.writeInt(value.length);
          stream.write(value);
          stream.flush();
        } else {
          System.out.println("DM:"+i+":"+(value.length==0?"-":Base64.encodeToString(value,Base64.NO_WRAP)));
        }
        if(System.out.checkError()) break;
      } catch(IOException disconnected){ break; }
    }
    System.exit(0);
  }
}
