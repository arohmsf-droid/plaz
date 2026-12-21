'use client';

import { useEffect, useState } from 'react';
import { Image as ImageIcon } from 'lucide-react';
import { createBrowserSupabaseClient, isSupabaseConfigured } from '@plaz/api';

interface ProductImg {
  id: string;
  published_bucket: string;
  published_path: string;
  alt_text: string | null;
  image_role: string;
  is_primary: boolean;
}

export function ProductGallery({ productId }: { productId: string }) {
  const [images, setImages] = useState<ProductImg[]>([]);
  const [selected, setSelected] = useState<string | null>(null);

  useEffect(() => {
    async function load() {
      if (!isSupabaseConfigured()) return;
      const supabase = createBrowserSupabaseClient();
      if (!supabase) return;
      const { data } = await supabase
        .from('product_images')
        .select('id, published_bucket, published_path, alt_text, image_role, is_primary')
        .eq('product_id', productId)
        .eq('review_status', 'approved')
        .eq('scan_status', 'clean')
        .not('published_path', 'is', null)
        .order('is_primary', { ascending: false })
        .order('sort_order', { ascending: true });
      const rows = (data ?? []) as ProductImg[];
      setImages(rows);
      if (rows[0]) {
        const { data: pub } = supabase.storage.from('product-images').getPublicUrl(rows[0].published_path);
        setSelected(pub.publicUrl);
      }
    }
    void load();
  }, [productId]);

  if (images.length === 0) {
    return (
      <div className="plaz-panel flex h-56 flex-col items-center justify-center gap-2 text-xs text-slate-400">
        <ImageIcon className="h-8 w-8 text-slate-600" />
        <span>Only admin-approved, scanned product images appear here.</span>
      </div>
    );
  }

  return (
    <div className="space-y-3">
      {selected && (
        // eslint-disable-next-line @next/next/no-img-element
        <img src={selected} alt="Selected product" className="h-72 w-full rounded-xl border border-white/10 object-cover" />
      )}
      <div className="flex gap-2 overflow-x-auto">
        {images.map((img) => {
          const supabase = createBrowserSupabaseClient();
          const url = supabase?.storage.from('product-images').getPublicUrl(img.published_path).data.publicUrl ?? '';
          return (
            <button key={img.id} type="button" onClick={() => setSelected(url)} className="shrink-0">
              {/* eslint-disable-next-line @next/next/no-img-element */}
              <img src={url} alt={img.alt_text ?? img.image_role} className="h-16 w-16 rounded-lg border border-white/15 object-cover" />
            </button>
          );
        })}
      </div>
    </div>
  );
}
