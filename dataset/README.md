# Default dataset

The drinks nearly every café sells. The button **Actions > Deploy to Supabase** loads them into the product library of the app.
From there the Super Admin imports them into restaurants or single venues: **AI > Import default dataset**.

    dataset/products/
      Coca-Cola 0.25/          the name of the product
        names.txt              other names, one per line: Kola, Coca Cola
        photo.jpg              how it looks in the app
        full/   *.jpg          as it is served, with the empty glass next to it if that is how you serve it
        empty/  *.jpg          as it comes back
        half/   *.jpg          half full, optional

* At least 5 full and 3 empty pictures, better 15 and 8, at most 40 of each. Below that a product is not used by the cameras.
* From the height and side of the counter camera, with the label visible, only this product in the picture.
* JPEG, at most 1.5 MB, about 1000 pixels wide. No people in the pictures.
* Only own pictures, or pictures whose licence allows commercial use.
* A picture deleted here is deleted from the library with the next deploy. Pictures taken in the app stay.

Drinks that are not in here are added in the app: **Products > Add > Teach the camera**.

Check: `python3 backend/deploy/dataset.py --check`
