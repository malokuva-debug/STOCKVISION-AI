# Default dataset

The drinks nearly every café sells, labelled full / half / empty, each with its product image. This is what the recognition of Gastro Smart is trained with.

    dataset/products/
      Coca-Cola 220ml/         the name of the product
        Coca-Cola.png          the product image in the app, .png or .jpg, any name
        names.txt              other names, one per line: Kola, Coca Cola (optional)
        full/   *.jpg          as it is served, with the empty glass next to it if that is how you serve it
        half/   *.jpg          half full
        empty/  *.jpg          as it comes back
    dataset/result.json        how well every product is recognised, written by the measurement

## From pictures to a venue

1. **Take the pictures.** In the app: Super Admin > AI > Product library > Add > *Save and take pictures*. Or as folders like above.
2. **Actions > Save and measure dataset.** Saves the pictures of the app here, trains, and measures with pictures that were left out of the training.
3. **Actions > Deploy to Supabase.** Drinks recognised at **93% or better** can now be imported. Below that the app does not hand them out.
4. **In the app:** open a venue > *Import default dataset*. The venue gets its own copy. *View dataset* shows it and takes single drinks out of the recognition.

Drinks that are not in here: Products > + > *Save and take pictures*. Only that venue learns them, its recorder box trains and measures by itself.

## Good pictures

* 20 full, 10 empty and 10 half per product. At least 5 full and 3 empty, at most 40 of each.
* From the height and side of the counter camera, 1 to 2 metres away, label visible, only this product in the picture.
* Not one series: other light, other place, another bottle, turned a little every time. Then the measurement is honest.
* No people. Only own pictures, or pictures whose licence allows commercial use.
* Changing the pictures of a product means measuring again.

## By hand

    MODELS=<folder> bash gateway/models.sh <folder>
    MODELS=<folder> python3 dataset/model.py prepare <folder with labelled pictures>     # turns, shrinks, checks, sorts in
    MODELS=<folder> python3 dataset/model.py measure
    python3 backend/deploy/dataset.py --check
